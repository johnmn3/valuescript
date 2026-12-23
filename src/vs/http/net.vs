(ns vs.http.net
  "vs.http.net — an HTTP/1.x server written in VS over the host bridge's net family (vs.host: listen, accept, read,
   write, close), for a host that owns sockets and nothing of HTTP: the native host (vs-load --host,
   src/engine/aot/vs-bridge-net.h) and the Python host's --bridge alike. What a request MEANS — its head,
   its body, the answer's bytes — is this namespace's; a socket call is the host's (vs/docs/architecture.md §Host
   capabilities). vs.http-server serves the same Ring handlers over the http family, where a host owns HTTP itself.

   (serve handler opts)   blocks, answering requests until the listener closes. opts: :host (default \"127.0.0.1\"),
                          :port (0: any), :on-listen (fn [port]) called once the socket listens.
   request map            {:request-method :get … :uri \"/x\" (the target before ?, as sent) :query-string \"a=1\"
                          (nil: none) :protocol \"HTTP/1.1\" :headers {\"host\" …} (names lower case; a repeated name
                          its last value) :body <byte string: the body's bytes as a string> (\"\" with none)
                          :host/conn <the connection's handle>}
   response map           {:status 200 :headers [[name value] …] (written in order; a map is written in its order)
                          :body <string, byte string or binary> :head? true (the head only: HEAD's answer)}

   THE WIRE, as Python's http.server answers (the hosts it replaces): every answer is HTTP/1.0 — one request a
   connection, the connection closed once the answer is written. A head is read up to its blank line (64 KiB at most:
   400 past it), then Content-Length bytes of body. A connection's bytes are a binary (vs.base.bin); the head and the
   body are handed to the handler as strings (one string view each: rt-bin-str), as a handler reads them. Connections are served side by side: one accept and one read per
   live connection are in flight together, and whichever the host answers first is served (vs.host/await-any!), so an
   idle connection (a browser's speculative one) never holds up another.

   THE MEMORY: each event — an accept, a read, a write answered — is a unit (vs.core/rt-unit-begin / rt-unit-end, as
   vs.http-server's requests): what handling it allocated goes with it. What lives across events — the connections'
   buffers, the requests in flight — is in this namespace's atoms, which hold it past the unit." {:vs/lang true}
  (:require [vs.host :as host]
            [vs.base.bin :as bin]
            [clojure.string :as str]))

(def MAX-HEAD 65536)

;; ── reading a request ────────────────────────────────────────────────────────────────────────────────────────
(defn- trim-ows [s]
  (let [n (.-length s)
        a (loop [i 0] (if (and (< i n) (let [c (.charCodeAt s i)] (or (= c 32) (= c 9)))) (recur (inc i)) i))
        z (loop [j n] (if (and (> j a) (let [c (.charCodeAt s (dec j))] (or (= c 32) (= c 9)))) (recur (dec j)) j))]
    (vs.core/rt-ssub s a z)))

(defn- lower-ascii [s]
  (if (nil? (re-find #"[A-Z]" s)) s (str/lower-case s)))

(defn- cut
  "the byte string s cut at each occurrence of sep (a byte-wise search): the pieces, in order"
  [s sep]
  (let [n (.-length s) k (.-length sep)]
    (loop [from 0 out []]
      (let [j (str/index-of s sep from)]
        (if (nil? j)
          (conj out (vs.core/rt-ssub s from n))
          (recur (+ j k) (conj out (vs.core/rt-ssub s from j))))))))

(defn parse-head
  "the request head's text (its lines, without the blank line) as {:request-method :uri :query-string :protocol
   :headers}, or nil when its request line is not METHOD SP TARGET SP HTTP/x.y"
  [head]
  (let [lines (cut head "\r\n")
        rl (cut (first lines) " ")]
    (when (and (= 3 (count rl)) (str/starts-with? (nth rl 2) "HTTP/") (pos? (.-length (first rl))))
      (let [target (nth rl 1)
            q (str/index-of target "?")]
        {:request-method (keyword (str/lower-case (first rl)))
         :method (first rl)
         :uri (if q (vs.core/rt-ssub target 0 q) target)
         :query-string (if q (vs.core/rt-ssub target (inc q) (.-length target)) nil)
         :protocol (nth rl 2)
         :headers (reduce (fn [m line]
                            (let [c (str/index-of line ":")]
                              (if (and c (pos? c))
                                (assoc m (lower-ascii (vs.core/rt-ssub line 0 c))
                                       (trim-ows (vs.core/rt-ssub line (inc c) (.-length line))))
                                m)))
                          {} (rest lines))}))))

(defn- digits? [s] (and (string? s) (some? (re-matches #"[0-9]+" s))))

(defn- head-end
  "the offset of the first CR LF CR LF among the first MAX-HEAD + 4 bytes of the binary b (n its length), or nil"
  [b n]
  (let [m (min n (+ MAX-HEAD 4))]
    (loop [i 0]
      (cond (> (+ i 4) m) nil
            (and (= 13 (binary-ubyte b i)) (= 10 (binary-ubyte b (+ i 1))) (= 13 (binary-ubyte b (+ i 2)))
                 (= 10 (binary-ubyte b (+ i 3)))) i
            :else (recur (inc i))))))

(defn- text "the bytes [a, z) of the binary b as a string (one cut, one string view)" [b a z]
  (vs.core/rt-bin-str (bin/slice b a z)))

(defn read-request
  "what the bytes `buf` (a binary; a byte string is taken) a connection has sent so far hold: {:need :more} (the
   request is not all here), {:bad status} (a head that cannot be read: its answer), or {:request req}"
  [buf]
  (let [buf (bin/bin buf)
        n (bin/len buf)
        e (head-end buf n)]
    (cond
      (nil? e) (if (> n MAX-HEAD) {:bad 431} {:need :more})
      :else
      (let [req (parse-head (text buf 0 e))
            cl (and req (get (:headers req) "content-length"))
            len (if (digits? cl) (parse-long cl) 0)
            start (+ e 4)]
        (cond
          (nil? req) {:bad 400}
          (< (- n start) len) {:need :more}
          :else {:request (assoc req :body (text buf start (+ start len)))})))))

;; ── writing an answer ────────────────────────────────────────────────────────────────────────────────────────
(def REASONS
  {200 "OK" 204 "No Content" 301 "Moved Permanently" 304 "Not Modified" 400 "Bad Request" 403 "Forbidden"
   404 "Not Found" 405 "Method Not Allowed" 411 "Length Required" 413 "Request Entity Too Large"
   415 "Unsupported Media Type" 431 "Request Header Fields Too Large" 500 "Internal Server Error"
   501 "Not Implemented"})

(defn- blen "the byte count of a body: a binary's count, a string's bytes" [x] (if (binary? x) (count x) (.-length x)))
(defn- byte-run?
  "is x a body of bytes: a binary, or a string-shaped leaf (the kernel types a leaf led by ':' or 0x01 as a keyword or
   a symbol, IMPL-PLAN.md §9 A8 — a file's bytes can start either way)"
  [x]
  (or (binary? x) (string? x) (symbol? x) (keyword? x)))

(defn response-bytes
  "the bytes of the answer `resp` (a binary): HTTP/1.0 status line, its headers in order, the blank line, the body
   (none for :head?)"
  [resp]
  (let [status (get resp :status 200)
        hs (get resp :headers [])
        body (get resp :body "")
        head (str "HTTP/1.0 " status " " (get REASONS status "") "\r\n"
                  (apply str (map (fn [[k v]] (str (if (keyword? k) (name k) k) ": " v "\r\n")) hs))
                  "\r\n")]
    (if (or (get resp :head?) (nil? body) (= 0 (blen body)))
      (bin/bin head)
      (bin/join [head body]))))

;; ── the loop ─────────────────────────────────────────────────────────────────────────────────────────────────
(def -accept (atom nil))   ; the accept request in flight
(def -bufs (atom {}))      ; connection -> the bytes it has sent so far
(def -reads (atom {}))     ; read request id -> connection
(def -writes (atom {}))    ; write request id -> connection

(defn- read-more! [c]
  (swap! -reads assoc (host/net-read-request c 65536 :b64) c))

(defn- drop-conn! [c]
  (swap! -bufs dissoc c)
  (host/op! [:net :close c]))

(def CHUNK 184320)          ; a streamed body's bytes a write: a multiple of 3 and of to-b64's slice (240 KiB of text)
(def -streams (atom {}))   ; connection -> {:body b :off n}: a body larger than CHUNK, written a CHUNK an event

(defn- write! [c bytes]
  (swap! -writes assoc (host/request! [:net :write c (bin/to-b64 bytes) "b64"]) c))

(defn- answer!
  "writes `resp` on connection c: in one write when its body is at most CHUNK bytes (or a text, or HEAD's); else the
   head, then the body a CHUNK a write, each sent when the one before it is answered (on-written!). Every allocation
   of an event is then bounded by CHUNK: one write of a 44 MB body built the joined bytes, their base64 (~59 MB) and
   the frame's copies in one unit — ~1.2 GB of large blocks, and the second such answer ran the slab out (MEASURED
   2026-12-05, vs.memstat around serve.vs's /program.wasm)"
  [c resp]
  (swap! -bufs dissoc c)
  (let [body (get resp :body "")]
    (if (and (not (get resp :head?)) (some? body) (byte-run? body) (> (blen body) CHUNK))
      (do (swap! -streams assoc c {:body body :off 0})
          (write! c (response-bytes (assoc resp :head? true))))
      (write! c (response-bytes resp)))))

(defn- on-written!
  "write request `rid` on connection c answered as `msg`: the next CHUNK of c's body, or the connection closed"
  [c msg]
  (let [st (get (deref -streams) c)]
    (if (and st (not (contains? msg "error")) (< (:off st) (blen (:body st))))
      (let [body (:body st) off (:off st) end (min (blen body) (+ off CHUNK))]
        (swap! -streams assoc c {:body body :off end})
        (write! c (if (binary? body) (bin/slice body off end) (vs.core/rt-ssub body off end))))
      (do (swap! -streams dissoc c)
          (host/op! [:net :close c])))))

(defn handle-one
  "answers one request map through `handler`: the response map; a throw is a 500 text/plain naming the error"
  [handler req]
  (try
    (let [r (handler req)]
      (if (map? r) r {:status 500 :headers [["Content-Type" "text/plain"]] :body "handler returned no response map"}))
    (catch Exception e
      {:status 500 :headers [["Content-Type" "text/plain"]] :body (str "handler threw: " (ex-message e))})))

(defn- on-read! [handler rid m]
  (let [c (get (deref -reads) rid)]
    (swap! -reads dissoc rid)
    (if (contains? m "error")
      (drop-conn! c)
      (let [v (get m "v")]
        (if (get v "eof")
          (drop-conn! c)
          (let [buf (bin/join [(get (deref -bufs) c (binary)) (bin/from-b64 (get v "data"))])
                r (read-request buf)]
            (cond
              (:request r) (answer! c (handle-one handler (assoc (:request r) :host/conn c)))
              (:bad r) (answer! c {:status (:bad r) :headers [["Content-Type" "text/plain"] ["Connection" "close"]]
                                   :body (str (:bad r) " " (get REASONS (:bad r)) "\n")})
              :else (do (swap! -bufs assoc c buf) (read-more! c)))))))))

(defn serve
  "listens and answers requests through `handler` (request map -> response map) until the host closes the bridge"
  [handler opts]
  (let [l (host/net-listen (get opts :host "127.0.0.1") (get opts :port 0))
        lh (:handle l)]
    (when-let [f (get opts :on-listen)] (f (:port l)))
    (reset! -accept (host/net-accept-request lh))
    (loop []
      (let [m (vs.core/rt-unit-begin)
            go (try
                 (let [acc (deref -accept)
                       [rid msg] (host/await-any! (into [acc] (concat (keys (deref -reads)) (keys (deref -writes)))))]
                   (cond
                     (= rid acc)
                     (do (reset! -accept (host/net-accept-request lh))
                         (when-not (contains? msg "error")
                           (let [c (long (get msg "v"))]
                             (swap! -bufs assoc c (binary))
                             (read-more! c)))
                         true)
                     (contains? (deref -reads) rid) (do (on-read! handler rid msg) true)
                     (contains? (deref -writes) rid)
                     (let [c (get (deref -writes) rid)]
                       (swap! -writes dissoc rid)
                       (on-written! c msg)
                       true)
                     :else true))
                 (catch Exception e (vs.core/rt-unit-end m) (throw e)))]
        (vs.core/rt-unit-end m)
        (when go (recur))))))
