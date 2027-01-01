(ns vs.host
  "vs.host — the guest side of the host bridge: ONE protocol every host serves (L18 C1; vs/docs/architecture.md
   §Host capabilities). A program's network, storage and timer calls are frames, not imports, so they work under the
   stock wasmtime CLI, Node, a Cloudflare Worker or Durable Object, and the browser page with the same program.

   THE WIRE. A program's op leaves on fd 1 as one frame
       ESC _ vshost SP <json> ESC \\          the json: [rid-or-null, family, verb, arg …]
   a host cuts the frames out of the program's stdout and passes every other byte through. An answer or an event
   returns on fd 0 as one JSON object a line:
       {\"t\":\"ans\",\"r\":<rid>,\"v\":<value>}      the answer to request <rid>     (or \"error\":\"<why>\" for a failure)
       {\"t\":\"<family>\", …}                     an event of that family (an http request, a socket ready, …)

   BYTES CROSS AS BYTES (U1, 2026-12-09). A body is never base64 text on this wire when the program asks for bytes:
       ESC _ vshost SP #<n> SP <json> ESC \\ <n raw bytes>    an op with a TAIL: the one binary argument of the op
                                                             (B1, vs.base.bin) is written null in the json and its
                                                             bytes follow the frame's end; the host hands them to the op
                                                             as its LAST argument (after every json argument)
       {\"t\":\"ans\",\"r\":<rid>,\"v\":<value>,\"bytes\":<n>}\\n <n raw bytes>
                                                             an answer (or event) with a TAIL: the n bytes after its
                                                             newline are the message's \"bytes\" — a binary, made by one
                                                             kernel copy of what fd 0 read (feed!); never parsed as text
   The json part needs no change of the frame cutter's search (a json array never starts with #, and no json holds a raw
   ESC); the line part none of a JSON reader's (a tail is counted, so a newline inside it is a byte, not an end).
   fetch is the first op on it: `:as :bytes` answers :body as a binary (\"as\" \"bytes\"; the host answers \"body\" null
   with the body's bytes as the tail), and a binary :body is sent as the frame's tail (\"benc\" \"bytes\"). Base64
   (`:as :b64`, `:body-as :b64`) is kept, unchanged, for the callers that still use it. A tail is a bridge op's, not an
   import group's: the bytes still cross fd 0 / fd 1 under the stock wasmtime CLI's WASI, so every host serves it
   with the same program (CLAUDE.md §Host capabilities).
   vs.dom keeps its own frames (vsdom) and its own message types; its messages and this namespace's share the one
   fd 0 reader below (pump!): a program has one reader, never two, and a message is filed by its \"t\" — the dom's types
   under :dom, \"ans\" under its rid, any other under its family.

   THE ANNOUNCEMENT. A host sets WASI env VS_HOST=<name> and VS_HOST_OPS=<family,family…> (net, http, fetch, kv, sql,
   timer, opfs, idb, worker, prove, random, ws). No host serves file ops as frames, so `fs` is never announced: a
   program's files are WASI's (a launcher's --dir preopens, the grant's :dirs), and a page's are opfs (H5). With no host (the stock `wasmtime` CLI, `vs test`) nothing is served and every request fails loudly:
   `no host serves op family :fetch`. op! is the raw writer — it checks nothing — so a host's own tests and a program
   that fires and forgets can write a frame anywhere. CONVERGENCE (Bazel IMPL-PLAN §2.3, capability plan §8.2): the
   VS_HOST_OPS value is grant-derived at launch (launch-env, announce), and a program checks its required-families
   manifest once at startup (check-world!, startup!) — require-family! stays the per-op backstop.

   THE FAMILIES. net (listen, accept, connect, read, write, close; bytes cross as base64 text or as UTF-8 text), http
   (the next request a host took; respond), fetch, kv (get, put, delete, list), sql (exec), timer (wait, count), opfs (write, read,
   delete, list) and idb (get, put, delete, keys) — the browser's storage (L14 C16); worker (the messages of the
   page that started this program as a Web Worker, and its posts back; and the parent's side — worker-spawn!, worker-send!,
   worker-next!, worker-close! — a page starting a wasm program in a Web Worker) and prove (the page's Noir prover:
   compile-noir, execute, prove, verify, vk, chonk — L18-ops); random (bytes of the host's CSPRNG); ws (WebSockets: an
   http event's upgrade accepted with tags, send by socket or by tag, close; the sockets' messages and closes come back
   as `ws-message` / `ws-close` events in the program's request loop — next-request hands them to on-ws-event!'s
   handler, so a program serving Ring requests serves its sockets in the same loop); proc (another program run by the host: run, spawn, wait — the native host, aot/vs-bridge.h). A wrapper
   decides nothing: each op is one platform call, each answer its result; what a request MEANS is the program's —
   including the order of a listing and the page a limit cuts (vs.cf.kv)." {:vs/lang true}
  (:require [System :as System] [vs.cljs.json :as json]
            [vs.cap :as cap]
            [vs.host.roots :as roots]))

;; ── the announcement ─────────────────────────────────────────────────────────────────────────────────────────────
(defn host-name
  "the name of the host serving this program (VS_HOST), nil with none"
  []
  (System/getenv "VS_HOST"))

(def -served (atom nil))

(defn served
  "the op families the host serves, a set of keywords (VS_HOST_OPS, comma separated); empty with no host. Read once and
   kept in -served: parsed per op it cost 0.36 ms of a 2.8 ms request (MEASURED 2026-10-26, a V8 profile of the sim's
   blob store under workerd; every op asks require-family!)"
  []
  (or (deref -served)
      (let [v (System/getenv "VS_HOST_OPS")
            s (if (or (nil? v) (= v ""))
                #{}
                (set (map (fn [s] (keyword (clojure.string/trim s)))
                          (clojure.string/split v #","))))]
        (reset! -served s)
        s)))

(defn serves?
  "does the host serve op family `family` (a keyword)?"
  [family]
  (contains? (served) family))

(defn raise
  "The one host-bridge throw into the guest (IMPL-PLAN section 1.4).
   The throw body is the same as vs.host.err/raise (carriers :require
   that tiny ns so they do not compile all of vs.host). Extra keys are
   optional: (raise msg cap iface code) or (raise msg cap iface code extra)."
  ([msg capability interface code]
   (raise msg capability interface code nil))
  ([msg capability interface code extra]
   (throw (ex-info msg (merge {:capability capability
                               :interface interface
                               :code code}
                              (or extra {}))))))

(def -world-checked
  "[roots families] — the Roots the per-op world check last ran against (identical?) and the families it passed under
   them, so an op family is checked once per bound grant, not once per op (served's reason, above)"
  (atom nil))

(defn- check-world-op!
  "THE MANDATORY WORLD CHECK (release gate G9, docs/release-model-PLAN.md §11.2): check-world! no longer runs only when a
   program calls it (startup!). Every op passes require-family!, which runs this once the host serves the family: with Roots bound (a Roots record in vs.cap/*roots*, bound by the host layer at instance
   start; before that the var holds its docstring, MEASURED 2026-12-13: a String, not nil, so only a record is a grant) an op family that names registry capabilities (vs.host.roots/
   family-aliases) is checked by vs.host.roots/check-world! against them — an ungranted family throws missing-grant at its
   first op even when the host announces it. With no Roots bound the announcement is the grant (launch-env derives
   VS_HOST_OPS from it) and the announcement check below decides, as before."
  [family]
  (let [r cap/*roots*]
    (when (and (roots/roots-record? r) (contains? roots/family-aliases family))
      (let [seen (deref -world-checked)
            fams (if (and (some? seen) (identical? (first seen) r)) (second seen) #{})]
        (when (not (contains? fams family))
          (roots/check-world! #{family} r (served))
          (reset! -world-checked [r (conj fams family)])))))
  nil)

(defn require-family!
  "throws unless the op family may run: `no host serves op family :x` unless the host serves it (the host's own world,
   as before), then the grant's world check (check-world-op!: missing-grant when bound Roots do not hold a family the host
   announces)"
  [family]
  (when (not (serves? family))
    (raise (str "no host serves op family " (pr-str family))
           "vs.host"
           (name family)
           "not-served"
           {:family family :host (host-name)}))
  (check-world-op! family)
  nil)

;; ── convergence (Bazel IMPL-PLAN §2.3; capability plan §6.2, §8.2) ────────────────────────────────────────────────
;; The announcement keeps its wire format (VS_HOST_OPS=<family,family…>) but its VALUE is derived from the grant at
;; launch (grant-ops / launch-env), and a program checks its required families once at startup (check-world!) instead
;; of discovering a missing family per op. require-family! above stays the backstop.

(def -unannounced
  "families a grant can name that no host serves as frames, so no announcement carries them: `fs` — a program's files
   are WASI's (the grant's :dirs, a launcher's --dir preopens) or, on a page, opfs; no wrapper has an `fs` op table, and
   announcing it told a program a host serves file ops none does (H5)"
  #{:fs})

(defn grant-ops
  "the vs.host families a Roots record r serves, as VS_HOST_OPS names, sorted: a family is served iff every capability
   vs.host.roots/family-aliases names for it is granted (vs.host.roots/granted-caps) and some host serves it as frames
   (-unannounced)"
  [r]
  (let [have (roots/granted-caps r)]
    (vec (sort (map name (filter (fn [fam] (and (not (contains? -unannounced fam))
                                                (every? (fn [c] (contains? have c)) (get roots/family-aliases fam))))
                                 (keys roots/family-aliases)))))))

(defn announce
  "the VS_HOST_OPS value a host launched under Roots r announces: grant-ops joined by commas (the wire format)"
  [r]
  (clojure.string/join "," (grant-ops r)))

(defn launch-env
  "the env a launcher hands a program it starts under grant (the §6.1 grant EDN), carrier :wasi or :frame: VS_HOST_OPS
   grant-derived; VS_HOST as given (nil: absent)"
  ([grant] (launch-env grant :wasi nil))
  ([grant carrier host]
   (let [r (roots/roots-from-grant (or grant {}) carrier)]
     (cond-> {"VS_HOST_OPS" (announce r)}
       (some? host) (assoc "VS_HOST" host)))))

;; Host-op families that satisfy a required vs.host family (VS_HOST_OPS).
;; :fs is served as :opfs on a frame host (the browser page's files); no host announces an `fs` family (H5:
;; -unannounced), so an announcement of `fs` satisfies nothing.
(def -served-aliases
  {:fs #{:opfs}
   :opfs #{:opfs}
   :net #{:net}
   :fetch #{:fetch}
   :http #{:http}
   :timer #{:timer}
   :random #{:random}
   :kv #{:kv}
   :idb #{:idb}
   :sql #{:sql}
   :worker #{:worker}
   :prove #{:prove}
   :ws #{:ws}})

(defn- cap->host-family
  "Map a required name (keyword family or registry string) to a VS_HOST_OPS family, or nil."
  [x]
  (cond (contains? -served-aliases x) x
        (= x "wasi:filesystem/types") :fs
        (= x "wasi:filesystem/preopens") :fs
        (= x "wasi:sockets/network") :net
        (= x "wasi:http/outgoing-handler") :fetch
        (= x "wasi:http/incoming-handler") :http
        (= x "wasi:clocks/wall-clock") :timer
        (= x "wasi:clocks/monotonic-clock") :timer
        (= x "wasi:random/random") :random
        (= x "wasi:keyvalue/store") :kv
        :else nil))

(defn- served-ok?
  [family served-ops]
  (let [alts (or (get -served-aliases family) #{family})]
    (boolean (some served-ops alts))))

(defn- check-served!
  "When the host has announced VS_HOST_OPS (served-ops non-empty), every
   required family that maps to a host op must be in that set."
  [required served-ops]
  (when (seq served-ops)
    (doseq [x required]
      (let [fam (cap->host-family x)]
        (when (and fam (not (served-ok? fam served-ops)))
          (throw (ex-info
                  (str "program requires " fam " — host serves " (pr-str served-ops))
                  {:capability (or (and (string? x) x) (str fam))
                   :interface (or (and (string? x) x) (str fam))
                   :code "not-served"
                   :required required
                   :served-ops served-ops}))))))
  nil)

(defn check-world!
  "Grant-restricted instantiation check (IMPL-PLAN section 8.2).
   Compares the program's required families to the instantiation grant
   (Roots, a grant map, or nil) and the host's announced VS_HOST_OPS.
   The grant is an explicit argument so W4-D (jolt-clj-body) can call
   this without first binding vs.cap/*roots*.

   Arities:
     (check-world! required grant) — served-ops defaults to (served)
     (check-world! required grant served-ops) — all explicit
     (check-world! required) — grant is the bound vs.cap/*roots*;
       served-ops is (served). Convenience only; W4-D should pass grant."
  ([required]
   (require 'vs.cap)
   (check-world! required (deref (ns-resolve 'vs.cap '*roots*)) (served)))
  ([required grant]
   (check-world! required grant (served)))
  ([required grant served-ops]
   (require 'vs.host.roots)
   (let [as-roots (deref (ns-resolve 'vs.host.roots 'as-roots))
         check (deref (ns-resolve 'vs.host.roots 'check-world!))
         roots (as-roots grant)
         have (check required roots served-ops)]
     (check-served! required served-ops)
     have)))

(defn check-announced!
  "the startup check with NO grant (no Roots: the host's own world), capability plan §8.2: the program's
   required-families manifest (vs.host family keywords such as :fs :fetch :timer) against the announcement served-ops
   (VS_HOST_OPS). Every required family must be announced; a mismatch throws ONE precise error, e.g.
   `program requires :fetch (wasi:http/types) — host serves #{:timer :random}` (:code \"missing-family\"). Returns
   served-ops. With a grant, check-world! (required grant served-ops) is the check — this helper is not a second
   check-world! arity."
  ([required] (check-announced! required (served)))
  ([required served-ops]
   (let [req (set required)
         fams (filter keyword? req)
         missing (sort (map name (remove (fn [f] (contains? served-ops f)) fams)))]
     (if (empty? missing)
       served-ops
       (let [f (keyword (first missing))
             c (first (get roots/family-aliases f))]
         (throw (ex-info (str "program requires " f (if c (str " (" c ")") "") " — host serves " (pr-str served-ops))
                         {:code "missing-family" :family f :capability c :required req :served-ops served-ops
                          :host (host-name)})))))))

(defn startup!
  "instance start for a program under grant (nil: the host's own): when a grant is given, its Roots are built and bound
   as vs.cap/*roots* (host layer, capability plan §6.3). Then ONE check of the manifest: with Roots (the grant's, or the
   bound vs.cap/*roots*) check-world! (required grant served-ops) against them and the announcement; with none,
   check-announced! against the announcement. Returns {:roots r-or-nil :served set :granted set}"
  ([manifest] (startup! manifest nil :wasi))
  ([manifest grant carrier]
   (let [r (when (some? grant) (roots/roots-from-grant grant carrier))
         _ (when r (roots/bind-roots! r))
         sv (served)
         rr (or r cap/*roots*)
         g (if (some? rr) (check-world! manifest rr sv) (check-announced! manifest sv))]
     {:roots r :served sv :granted g})))

;; ── the frames ───────────────────────────────────────────────────────────────────────────────────────────────────
(def -needs-escape #"[\x00-\x1f\"\\]")

(defn- -frame-arg
  "one element of a frame's JSON array as vs.cljs.json writes it. A string longer than 128 bytes that needs no escape —
   a base64 body, the bulk of a frame — is its text in quotes, found plain by one regex scan in place of the codec's
   character-at-a-time check (MEASURED 2026-10-26, wasmtime, a 266,668-byte string: 88-200 ms checked a character at
   a time, 12.6 ms by the scan; a shorter string is cheaper checked by the codec). Every program on this bridge links
   the regex module already (served splits with one)."
  [x]
  (if (and (string? x) (> (.-length x) 128) (nil? (re-find -needs-escape x)))
    (str "\"" x "\"")
    (json/write-str x)))

(defn frame
  "the bytes of one frame: ESC _ vshost SP <json of [rid family verb arg …]> ESC \\ — the op written by vs.cljs.json in
   one call, or, when an argument is a string longer than 128 bytes, element by element (-frame-arg): the same text"
  [rid op]
  (let [v (into [rid] op)]
    (str "\u001b_vshost "
         (if (some (fn [x] (and (string? x) (> (.-length x) 128))) v)
           (str "[" (clojure.string/join "," (map -frame-arg v)) "]")
           (json/write-str v))
         "\u001b\\")))

(defn- -tail-of
  "the one binary argument of op (B1), nil when it has none"
  [op]
  (reduce (fn [_ x] (if (binary? x) (reduced x) nil)) nil op))

(defn- -send!
  "writes op as one frame on fd 1: a plain frame, or — when an argument is a binary — the frame with a TAIL (THE WIRE,
   BYTES CROSS AS BYTES): that argument null in the json, its bytes after the frame's end, written as they are (the
   binary's bytes as a byte string: one copy, no text encoding)"
  [rid op]
  (let [b (-tail-of op)]
    (if (nil? b)
      (print (frame rid op))
      (let [f (frame rid (mapv (fn [x] (if (binary? x) nil x)) op))]
        (print (str "\u001b_vshost #" (count b) " " (subs f 9)))
        (print (vs.core/rt-bin-str b))))
    nil))

(defn op!
  "writes the op (a vector [family verb arg …]) as one fire-and-forget frame (rid null) on fd 1; nil. A binary argument
   goes as the frame's tail (THE WIRE)"
  [op]
  (-send! nil op)
  nil)

;; ── the one fd 0 reader ──────────────────────────────────────────────────────────────────────────────────────────
;; No lazy seq inside the read and await loops: a seq over a vector made inside a loop's iteration (`seq`, `keep`)
;; outlives the request's unit — two 576-byte blocks an await, MEASURED on the Durable Object host 2026-10-26
;; — so the tests are counts and the scan a reduce.
(def -linebuf (atom []))     ; fd 0's text since its last newline, as the pieces read, oldest first
(def -open (atom true))
(def -answers (atom {}))     ; rid -> the answer message
(def -events (atom {}))      ; family keyword -> a vector of messages, oldest first
(def -next-rid (atom 0))

(def -dom-types #{"ev" "pop" "a" "fetch" "xhr" "es" "wk" "hello" "raf" "obs"})
(def -ws-types #{"ws-message" "ws-close"})   ; a socket's events: filed with the http requests, in arrival order

(defn open?
  "has the host not closed fd 0 (end of input) yet?"
  []
  (deref -open))

(defn- -int
  "a JSON number (vs.cljs.json reads every number as a double) as the integer it names; anything else as it is"
  [x]
  (if (number? x) (long x) x))

(defn- route!
  [m]
  (let [t (get m "t")]
    (cond
      (= t "ans") (swap! -answers assoc (long (get m "r")) m)
      (contains? -dom-types t) (swap! -events update :dom (fn [v] (conj (or v []) m)))
      (contains? -ws-types t) (swap! -events update :http (fn [v] (conj (or v []) m)))
      (string? t) (swap! -events update (keyword t) (fn [v] (conj (or v []) m)))
      :else nil)
    nil))

(defn- join-range
  "the text of the strings v[lo..hi), in order: a balanced tree of str, each character copied about log2(hi - lo) times"
  [v lo hi]
  (let [n (- hi lo)]
    (cond (= n 0) ""
          (= n 1) (nth v lo)
          :else (let [mid (+ lo (quot n 2))] (str (join-range v lo mid) (join-range v mid hi))))))

;; a message's TAIL being read (THE WIRE, BYTES CROSS AS BYTES): nil, or [message bytes-still-wanted pieces-read]
(def -tail (atom nil))

(defn- tail-done!
  "files the message whose tail's pieces (byte strings, in order) are all read, its \"bytes\" the binary of them: one
   kernel copy (rt-bin-of) of a tail read in one piece, the pieces joined once first otherwise"
  [m parts]
  (let [n (count parts)
        s (cond (= n 0) "" (= n 1) (nth parts 0) :else (join-range parts 0 n))]
    (route! (assoc m "bytes" (vs.core/rt-bin-of s)))))

(defn- line!
  "one complete line from fd 0: a message filed, or — when it announces a tail (\"bytes\" n) — held until its n bytes
   are read"
  [l]
  (when (not (clojure.string/blank? l))
    (let [m (json/read-str l)
          n (get m "bytes")]
      (cond (not (number? n)) (route! m)
            (<= n 0) (tail-done! m [])
            :else (reset! -tail [m (long n) []])))))

(defn feed!
  "files each complete message in `chunk`, text read from fd 0 (pump!'s read): the chunk is cut at each newline by
   index, within the chunk only; a line's earlier pieces wait in -linebuf and are joined once, when its newline comes.
   A host answer of several MB (a page's /deref, a client's post body) arrives over many 64 KB reads: re-joining and
   regex-splitting the whole buffer per read copied it once per read. A line that announces a tail (\"bytes\" n) is
   followed by n raw bytes, taken by count, never cut at a newline: the whole chunk when the tail spans it (no copy),
   else its part (one copy)"
  [chunk]
  (loop [from 0]
    (let [t (deref -tail)
          size (count chunk)]
      (if (some? t)
        (when (< from size)
          (let [[m want parts] t
                k (min want (- size from))
                piece (if (and (= from 0) (= k size)) chunk (subs chunk from (+ from k)))
                parts (conj parts piece)]
            (if (= k want)
              (do (reset! -tail nil) (tail-done! m parts))
              (reset! -tail [m (- want k) parts]))
            (recur (+ from k))))
        (let [j (clojure.string/index-of chunk "\n" from)]
          (if (nil? j)
            (when (< from size) (swap! -linebuf conj (subs chunk from)))
            (let [pend (deref -linebuf)
                  l (if (pos? (count pend))
                      (let [v (conj pend (subs chunk from j))]
                        (reset! -linebuf [])
                        (join-range v 0 (count v)))
                      (subs chunk from j))]
              (line! l)
              (recur (inc j)))))))))

(defn pump!
  "reads what fd 0 holds, waiting up to `ms` for it (nil: until something arrives), and files each complete message
   under its rid or family (feed!); the number of bytes read, 0 on a timeout or after the end of input"
  [ms]
  (if (and (deref -open) (wasi/fd-ready? 0 (if (nil? ms) 3600000 ms)))
    (let [chunk (wasi/fd-read 0 65536)]
      (if (nil? chunk)
        (do (reset! -open false) 0)
        (do (feed! chunk)
            (.-length chunk))))
    0))

(defn take-events!
  "removes and returns every filed message of `family` (a keyword), oldest first"
  [family]
  (let [v (get (deref -events) family)]
    (when (pos? (count v)) (swap! -events dissoc family))
    (or v [])))

(defn next-event!
  "the next message of `family` (a keyword): the oldest filed, else the next one to arrive within `ms` (nil: wait for
   it); nil on a timeout or once the host closed"
  [family ms]
  (loop []
    (let [v (get (deref -events) family)]
      (if (pos? (count v))
        (do (swap! -events assoc family (subvec v 1)) (first v))
        (if (deref -open)
          (do (pump! ms)
              (if (pos? (count (get (deref -events) family)))
                (recur)
                (if (nil? ms) (recur) nil)))
          nil)))))

;; ── requests ─────────────────────────────────────────────────────────────────────────────────────────────────────
(defn request!
  "sends the op (a vector [family verb arg …]) as a request: its rid. The family must be served (else it throws
   `no host serves op family :x`). Nothing is read; (await! rid) takes the answer. Its frame goes to fd 1 whatever *out* is
   bound to: nobody else can answer it. MEASURED before (2027-01-01): a proc-run inside `with-out-str` put its frame in the
   string, and ended `the host closed before answering`."
  [op]
  (require-family! (first op))
  (let [rid (swap! -next-rid inc)]
    (binding [*out* System/out] (-send! rid op))
    rid))

(defn answer
  "the answer message to `rid` if it has arrived (removing it), else nil — nothing is read"
  [rid]
  (let [m (get (deref -answers) rid)]
    (when m (swap! -answers dissoc rid))
    m))

(defn- closed! []
  (raise "the host closed before answering" "vs.host" "vs.host" "host-closed"
         {:host (host-name)}))

(defn await-any!
  "blocks until one of the requests `rids` is answered: [rid answer-message]. Throws if the host closes first."
  [rids]
  (loop []
    (let [hit (reduce (fn [_ r] (let [m (answer r)] (if m (reduced [r m]) nil))) nil rids)]
      (cond hit hit
            (not (deref -open)) (closed!)
            :else (do (pump! nil) (recur))))))

(defn await!
  "blocks until request `rid` is answered: the message {\"v\" … } or {\"error\" …}. Throws if the host closes first."
  [rid]
  (second (await-any! [rid])))

(defn value-of
  "the value of an answer message; an error answer throws ex-info with the host's reason
   and the section 1.4 keys :capability, :interface, :code (additive; :answer is kept)"
  [m]
  (if (contains? m "error")
    (raise (str (get m "error"))
           (or (get m "capability") (get m :capability) "vs.host")
           (or (get m "interface") (get m :interface) "vs.host")
           (or (get m "code") (get m :code) "host-error")
           {:answer m})
    (get m "v")))

(defn value!
  "sends the op, waits for its answer and returns its value; a failure answer throws ex-info with the host's reason"
  [op]
  (value-of (await! (request! op))))

;; ── net ──────────────────────────────────────────────────────────────────────────────────────────────────────────
(defn net-listen
  "listens on `port` (0: any) at `host` (default 127.0.0.1): {:handle h :port p}"
  ([port] (net-listen "127.0.0.1" port))
  ([host port]
   (let [v (value! [:net :listen host port])]
     {:handle (long (get v "h")) :port (long (get v "port"))})))

(defn net-accept-request
  "starts waiting for a connection on listener `h`: the request id (its answer value is the connection's handle)"
  [h]
  (request! [:net :accept h]))

(defn net-accept
  "the handle of the next connection listener `h` takes (blocks)"
  [h]
  (long (value-of (await! (net-accept-request h)))))

(defn net-connect
  "connects to `host` `port`: the connection's handle; a refusal throws"
  [host port]
  (long (value! [:net :connect host port])))

(defn net-read-request
  "starts a read of up to `max` bytes from `h`, delivered as base64 text (:b64) or UTF-8 text (:text): the request
   id; its answer value (value-of) is {\"data\" s \"eof\" bool}"
  [h max enc]
  (request! [:net :read h max (name enc)]))

(defn net-read
  "up to `max` bytes from connection `h` (blocks until some arrive): a string — base64 text for :b64, UTF-8 text for
   :text — or nil at end of input"
  [h max enc]
  (let [m (await! (net-read-request h max enc))
        v (get m "v")]
    (cond (contains? m "error") (raise (str (get m "error")) "vs.host" "net" "host-error"
                                         {:handle h :answer m})
          (get v "eof") nil
          :else (get v "data"))))

(defn net-write
  "writes `data` to connection `h` — base64 text for :b64, UTF-8 text for :text; the number of bytes written"
  [h data enc]
  (long (value! [:net :write h data (name enc)])))

(defn net-close
  "closes connection or listener `h`"
  [h]
  (value! [:net :close h]))

;; ── http: the requests a host took ───────────────────────────────────────────────────────────────────────────────
(def -taken (atom #{}))      ; ids of http requests answered by ws-accept! or forward!: their respond! is nothing
(def -ws-handler (atom nil)) ; the program's handler of socket events (on-ws-event!); nil: they are dropped

(defn on-ws-event!
  "makes `f`, a fn of one socket event, the program's handler of its sockets' events — {:ws/event :message :ws/id sid
   :ws/text text} (:ws/b64 base64 text instead for a binary message) or {:ws/event :close :ws/id sid :ws/code n
   :ws/reason s}. One per program: a later call replaces it; with none an event is dropped. next-request calls it, in
   the request loop, as each event arrives; a throw is printed and dropped (the loop goes on). nil"
  [f]
  (reset! -ws-handler f)
  nil)

(defn- ws-event [m]
  (if (= "ws-message" (get m "t"))
    {:ws/event :message :ws/id (get m "socket") :ws/text (get m "text") :ws/b64 (get m "b64")}
    {:ws/event :close :ws/id (get m "socket") :ws/code (get m "code") :ws/reason (get m "reason")}))

(defn- ws-dispatch!
  "one socket event: the handler called, then — on a host that delivers it as a turn (a Durable Object: the event's
   \"id\") — the turn ended by a respond of that id, which the host answers no one with"
  [m]
  (let [f (deref -ws-handler)]
    (when (some? f)
      (try (f (ws-event m))
           (catch Exception e (println (str "vs.host: the ws event handler threw: " (ex-message e))))))
    (when (some? (get m "id")) (op! [:http :respond (get m "id") 204 {} "" nil]))
    nil))

(defn next-request
  "the next HTTP request the host took, as a Ring request map {:request-method :uri :query-string :headers :body
   :host/id} (headers' names lower case; :body the UTF-8 text of the body; :body-b64 present, base64 text of the
   bytes, only when the body is not UTF-8 text — then :body is \"\"; :cf the platform's own request properties as a map —
   Cloudflare's request.cf: country, colo … — nil on a host with none), blocking until there is one; nil once the host closed.
   A socket's event (ws-message, ws-close) that arrives first goes to on-ws-event!'s handler, here, and the wait goes on"
  []
  (require-family! :http)
  (loop []
    (let [m (next-event! :http nil)]
      (cond
        (nil? m) nil
        (contains? -ws-types (get m "t")) (do (ws-dispatch! m) (recur))
        :else
        (let [u (get m "url")
              q (clojure.string/index-of u "?")]
          {:host/id (-int (get m "id"))
           :request-method (keyword (clojure.string/lower-case (get m "method")))
           :href (get m "href")
           :uri (if q (subs u 0 q) u)
           :query-string (if q (subs u (inc q)) nil)
           :headers (get m "headers")
           :body (get m "body")
           :body-b64 (get m "body_b64")
           :cf (get m "cf")
           :remote-addr (get m "remote")})))))

(defn respond!
  "answers request `id` (a request map's :host/id) with a Ring response {:status :headers :body}; the body is UTF-8
   text, or (:body-b64) base64 text for bytes. A request already answered by ws-accept! or forward! is left as it is"
  [id resp]
  (if (contains? (deref -taken) id)
    (swap! -taken disj id)
    (op! [:http :respond id (get resp :status 200) (get resp :headers {}) (get resp :body "") (get resp :body-b64)]))
  nil)

(defn forward!
  "answers http request `id` with what the Durable Object `name` of namespace binding `binding` answers for the request
   itself — the platform's request handed to the object's stub unchanged (its method, headers and body), at `url` when
   given (nil: its own URL), and the object's response returned unchanged: a WebSocket upgrade's 101 and its socket
   reach the client (H2). `headers` (a map, or nil) are set over the request's own — the Worker's word to the object.
   Nothing of the request crosses the program. Its respond! is then nothing. nil"
  ([id binding name url] (forward! id binding name url nil))
  ([id binding name url headers]
   (require-family! :do)
   (op! [:http :forward id binding name url headers])
   (swap! -taken conj id)
   nil))

;; ── ws: WebSockets (an upgrade accepted; send, send by tag, close) ──────────────────────────────────────────────────
(defn ws-accept!
  "answers http request `id` — a WebSocket upgrade (header upgrade: websocket) — by accepting its socket, tagged with
   `tags` (strings: on a Durable Object its hibernation tags; ws-send-tag! reaches every socket a tag names): the
   socket's id, a string. Its respond! is then nothing. A refusal (no ws family, not an upgrade) throws and leaves the
   request to its respond!"
  [id tags]
  (let [sid (value! [:ws :accept id (vec (map str tags))])]
    (swap! -taken conj id)
    sid))

(defn ws-send!
  "sends `text` on socket `sid`: true, false when no such socket is open"
  [sid text]
  (value! [:ws :send sid text]))

(defn ws-send-tag!
  "sends `text` on every open socket tagged `tag`: how many"
  [tag text]
  (long (value! [:ws :send-tag tag text])))

(defn ws-close!
  "closes socket `sid` with `code` (nil: 1000) and `reason` (nil: none); nil"
  [sid code reason]
  (value! [:ws :close sid (or code 1000) (or reason "")])
  nil)

;; ── fetch ────────────────────────────────────────────────────────────────────────────────────────────────────────
(defn- fetch-op [url init]
  (let [as (get init :as)
        body (get init :body nil)]
    [:fetch :get url (get init :method "GET") (get init :headers {}) body
     (cond (= as :b64) "b64" (= as :bytes) "bytes" :else nil)
     (get init :cf nil)
     (cond (binary? body) "bytes" (= (get init :body-as) :b64) "b64" :else nil)]))

(defn- fetch-response [m]
  (if (contains? m "error")
    {:error (get m "error")}
    (let [v (get m "v")
          b (get m "bytes")]
      {:status (-int (get v "status")) :headers (get v "headers") :body (if (binary? b) b (get v "body"))})))

(defn fetch
  "the response of an HTTP request: {:status n :headers {name value} :body text}, or {:error why} when no response
   came (a refused connection is an answer, not a trap). `init`: {:method \"GET\" :headers {…} :body text :as :bytes} —
   :as :bytes answers :body as a binary (B1, `binary?`): the body's bytes cross fd 0 as raw bytes (THE WIRE, BYTES
   CROSS AS BYTES), never as text; :as :b64 answers :body as base64 text (kept for its callers); a binary :body is sent
   as its bytes, raw, after the op's frame; :body-as :b64 says a string :body is base64 text of the bytes to send (kept
   for its callers); :cf {…} is the platform's own fetch option (Cloudflare's `cf`, e.g. {\"cacheTtl\" 0}), handed to
   the host verbatim — a host that has no such option ignores it."
  ([url] (fetch url {}))
  ([url init]
   (require-family! :fetch)
   (fetch-response (await! (request! (fetch-op url init))))))

(def FETCH-ALL-LIMIT 32)

(defn fetch-all
  "the responses of the requests `reqs` ([url init] each, `init` as fetch's), in their order: up to `limit` (default
   FETCH-ALL-LIMIT) in flight at once — each answer taken as it arrives frees a place for the next request — so a
   batch costs about one round trip per `limit` requests, not one per request (MEASURED 2026-10-26: the mirror's
   page read its 563 blocks one GET at a time, 84 s to its first paint)"
  ([reqs] (fetch-all reqs FETCH-ALL-LIMIT))
  ([reqs limit]
   (require-family! :fetch)
   (let [reqs (vec reqs)
         n (count reqs)]
     (loop [sent 0 flying {} out (vec (repeat n nil)) done 0]
       (cond
         (= done n) out
         (and (< sent n) (< (count flying) limit))
         (let [[url init] (nth reqs sent)]
           (recur (inc sent) (assoc flying (request! (fetch-op url (or init {}))) sent) out done))
         :else
         (let [[rid m] (await-any! (vec (keys flying)))]
           (recur sent (dissoc flying rid) (assoc out (get flying rid) (fetch-response m)) (inc done))))))))

;; ── kv ───────────────────────────────────────────────────────────────────────────────────────────────────────────
;; `ns` names the store: "" the host's own (a Durable Object's storage, else the binding KV), else a binding's name
(defn kv-get
  "the string at key `k`, nil when absent"
  ([k] (kv-get "" k))
  ([ns k] (value! [:kv :get ns k])))
(defn kv-put
  "stores string `v` at key `k`"
  ([k v] (kv-put "" k v))
  ([ns k v] (value! [:kv :put ns k v]) nil))
(defn kv-delete
  "removes key `k`"
  ([k] (kv-delete "" k))
  ([ns k] (value! [:kv :delete ns k]) nil))
(defn kv-get-with-metadata
  "{\"value\" v \"metadata\" m} at key `k` of namespace `ns`: v nil when absent, m nil when the put stored none (a
   KV binding's getWithMetadata; an object's own storage keeps a put's metadata beside the value)"
  [ns k]
  (value! [:kv :getx ns k]))
(defn kv-list
  "the keys starting with `prefix`, sorted (the host lists them in its own order; the order promised is made here)"
  ([prefix] (kv-list "" prefix))
  ([ns prefix] (vec (sort (value! [:kv :list ns prefix])))))

;; kv with write options, and a page of keys — the extras vs.cf.kv reads
(defn kv-put-opts
  "stores string `v` at key `k` of namespace `ns` with write options {\"expirationTtl\" s \"expiration\" t \"metadata\" m}"
  [ns k v opts]
  (value! [:kv :put ns k v opts])
  nil)
(defn kv-list-page
  "what the host answers for a page of keys of namespace `ns`: a KV binding's page {\"keys\" [{\"name\" n} …]
   \"list_complete\" bool \"cursor\" c} as the binding gave it, or — an object's own storage has no pages — its whole
   listing {\"keys\" [{\"name\" n} …]} with no \"list_complete\"; vs.cf.kv orders and cuts that into a page"
  [ns prefix limit cursor]
  (value! [:kv :listx ns prefix limit cursor]))

;; ── analytics ────────────────────────────────────────────────────────────────────────────────────────────────────
(defn analytics-write
  "writes one Analytics Engine data point through binding `binding`: blobs, doubles and indexes (vectors); nil"
  [binding blobs doubles indexes]
  (value! [:analytics :write binding blobs doubles indexes])
  nil)

;; ── do: a Durable Object stub's fetch ────────────────────────────────────────────────────────────────────────────
(defn do-fetch
  "fetches `url` from the Durable Object `name` of namespace binding `binding`: {:status n :headers {…} :body text};
   a failure throws"
  ([binding name url] (do-fetch binding name url {}))
  ([binding name url init]
   (let [v (value! [:do :fetch binding name url (get init :method "GET") (get init :headers {}) (get init :body nil)
                    (if (= (get init :as) :b64) "b64" nil)])]
     {:status (-int (get v "status")) :headers (get v "headers") :body (get v "body")})))

;; ── binding: a service or assets binding's fetch ─────────────────────────────────────────────────────────────────
(defn binding-fetch
  "fetches `url` through the fetcher binding `name` (env.ASSETS, a service binding): {:status n :headers {…} :body
   text} — :as :b64 for base64 text; :body-as :b64 says the request :body is base64 text of the bytes to send (a PUT
   of a blob through a disk or service binding); a failure throws"
  ([name url] (binding-fetch name url {}))
  ([name url init]
    (let [v (value! [:binding
                     :fetch
                     name
                     url
                     (get init :method "GET")
                     (get init :headers {})
                     (get init :body nil)
                     (if (= (get init :as) :b64) "b64" nil)
                     (if (= (get init :body-as) :b64) "b64" nil)])]
      {:status (-int (get v "status")) :headers (get v "headers") :body (get v "body")})))

;; ── opfs, idb: the browser's storage (L14 C16; VSv1's OPFS L3 and IndexedDB tiers, 1b37d45e:src/vs/eve/opfs_page_pool.js,
;; idb_page_pool.js) ──────────────────────────────────────────────────────────────────────────────────────────────
;; opfs: text files by name in the origin-private file system (the page host: one directory, `vs`); idb: strings by key in
;; an IndexedDB object store `store` (the page host: database `vs`). Under workerd an object's storage serves idb (its keys
;; `store` NUL `key`), so a program written for the browser's IndexedDB runs in a Durable Object unchanged.
(defn opfs-write "writes text `v` as the file `name`" [name v] (value! [:opfs :write name v]) nil)
(defn opfs-read "the text of the file `name`, nil when absent" [name] (value! [:opfs :read name]))
(defn opfs-delete "removes the file `name`" [name] (value! [:opfs :delete name]) nil)
(defn opfs-list "the file names, sorted" [] (vec (sort (value! [:opfs :list]))))
(defn idb-get "the string at `k` in object store `store`, nil when absent" [store k] (value! [:idb :get store k]))
(defn idb-put "stores string `v` at `k` in object store `store`" [store k v] (value! [:idb :put store k v]) nil)
(defn idb-delete "removes `k` from object store `store`" [store k] (value! [:idb :delete store k]) nil)
(defn idb-keys "the keys of object store `store`, sorted" [store] (vec (sort (value! [:idb :keys store]))))

;; ── sql ──────────────────────────────────────────────────────────────────────────────────────────────────────────
(defn sql-exec
  "runs one statement with `params`: a vector of rows, each a map {column value} (empty for a statement without rows)"
  ([text] (sql-exec text []))
  ([text params] (vec (value! [:sql :exec text params]))))

(defn sql-meta
  "the result columns of one statement, prepared and not run: a vector of [label table], in column order (table \"\"
   for an expression)"
  [text]
  (vec (map vec (value! [:sql :meta text]))))

;; ── timer ────────────────────────────────────────────────────────────────────────────────────────────────────────
(defn timer-wait
  "waits `ms` milliseconds (the host's wait, which the platform makes without blocking its thread); nil"
  [ms]
  (value! [:timer :wait ms])
  nil)

(defn timer-waits
  "how many `timer wait`s the host has answered this program — the host's own count, so a driver can tell a wait the
   host's op served from one WASI poll_oneoff served (L15 C24, round 3)"
  []
  (-int (value! [:timer :count])))

;; ── worker: a program the page started as a Web Worker ───────────────────────────────────────────────────────────
;; The page host starts such a program in a Web Worker and sets WASI env VS_WORKER=1 for it (the announcement
;; worker? reads); the spawner's messages arrive on fd 0 as events of family :worker carrying the message's JSON
;; text under "text", and a post back is one fire-and-forget frame. A program that is not a worker never serves:
;; its entry is guarded by worker?, so under `vs test` or a CLI host the loop below is never entered.
(defn worker?
  "was this program started as a Web Worker (the page host sets VS_WORKER=1 when it spawns one)?"
  []
  (= "1" (System/getenv "VS_WORKER")))

(defn worker-recv!
  "the spawner's next message, as its JSON text: blocks up to `ms` (nil: until one arrives); nil on a timeout or
   once the host closed (the page closed the worker)"
  [ms]
  (let [m (next-event! :worker ms)]
    (when m (get m "text"))))

(defn worker-post-parent!
  "posts `text` (a JSON text) to the spawner; nil"
  [text]
  (op! [:worker :post text])
  nil)

(defn- -take-from!
  "removes and returns the oldest filed message of `family` whose \"r\" is `r`, nil when none is filed"
  [family r]
  (let [v (get (deref -events) family)
        i (loop [k 0]
            (cond
              (>= k (count v)) -1
              (= (-int (get (nth v k) "r")) r) k
              :else (recur (inc k))))]
    (when (>= i 0)
      (swap! -events assoc family (into (subvec v 0 i) (subvec v (inc i))))
      (nth v i))))

(defn worker-spawn!
  "the parent's side of `worker`: starts the wasm program at `url` in a Web Worker of the page host and answers its id.
   `mode` :host — a vs.host worker program (VS_WORKER=1: each worker-send! reaches its worker-recv!, its
   worker-post-parent! comes back as {:text …}); :stdio — a plain program (a worker-send! is its fd 0's bytes as given, its
   output comes back as {:out …}). Its exit comes back as {:exit code}; worker-next! takes each in order"
  [url mode]
  (long (value! [:worker :spawn url (name mode)])))

(defn worker-send!
  "sends `text` to worker `wid` (worker-spawn!'s answer): a :host worker's next message, or a :stdio worker's fd 0 bytes"
  [wid text]
  (value! [:worker :send wid text])
  nil)

(defn worker-close!
  "stops worker `wid`; nothing more comes from it"
  [wid]
  (op! [:worker :close wid])
  nil)

(defn worker-next!
  "the next message from worker `wid`, oldest first: {:text s} (a post), {:out s} (output, as text) or {:exit code} (its
   last); blocks until one arrives (`ms` nil) or up to `ms` for each read of fd 0 — nil on such a timeout or once the host
   closed. Messages of other workers stay filed for them"
  [wid ms]
  (let [as-message (fn [m]
                     (cond
                       (contains? m "text") {:text (get m "text")}
                       (contains? m "out") {:out (get m "out")}
                       :else {:exit (-int (get m "exit"))}))]
    (loop []
      (let [m (-take-from! :wkr wid)]
        (cond
          (some? m) (as-message m)
          (not (deref -open)) nil
          (and (= 0 (pump! ms)) (some? ms))
          (let [m (-take-from! :wkr wid)]
            (when (some? m) (as-message m)))
          :else (recur))))))

(def random-source
  "nil: random-hex asks the host's `random` family. Else a fn of n answering 2n lowercase hex digits — what a program
   run without a host (a test) installs (reset!) in its place, never a host program"
  (atom nil))

(defn random-hex
  "`n` bytes of the host's entropy (its CSPRNG: a page's crypto.getRandomValues), as 2n lowercase hex digits. A compiled
   program has no random_get of its own (core.vs RANDOM: rand is xorshift over a clock seed), so an IV or a key a program
   must not repeat comes from here — family `random`. A program run with no host (a test under the plain wasmtime CLI,
   which serves no family) installs its own source in random-source; a host program leaves it nil"
  [n]
  (let [f (deref random-source)]
    (if (some? f) (f n) (value! [:random :bytes n]))))

;; ── prove: the page's Noir prover (L18-ops) ──────────────────────────────────────────────────────────────────────
;; The page serves these (its noir_js + bb.js): a request is one op, its answer the prover's own value, a rejection
;; a throw. `circuit` is a compile result ({:bytecode :abi …} as data); bytes cross as base64 text.
(defn prove-compile-noir
  "compiles a Noir project ({relative path → source text}) with the named gadget libraries merged under it: the
   host's answer (noir_wasm's {program {bytecode abi hash noir_version}}, or the relay's {bytecode abi …})"
  [sources libs]
  (value! [:prove :compile-noir sources libs]))

(defn prove-execute
  "executes `circuit` over `inputs` (the witness inputs as data): the witness (base64 text of the gzipped
   msgpack-compact witness)"
  [circuit inputs]
  (value! [:prove :execute circuit inputs]))

(defn prove-prove
  "proves `circuit` over `witness` (prove-execute's answer): {:proof base64-text :public-inputs […]}"
  [circuit witness]
  (let [v (value! [:prove :prove circuit witness])]
    {:proof (get v "proof") :public-inputs (or (get v "publicInputs") (get v "public-inputs"))}))

(defn prove-verify
  "does `proof` (base64 text) verify for `circuit` over `public-inputs`? a boolean"
  [circuit proof public-inputs]
  (value! [:prove :verify circuit proof public-inputs]))

(defn prove-vk
  "the verification key of `circuit`, as base64 text"
  [circuit]
  (value! [:prove :vk circuit]))

(defn prove-chonk
  "a Chonk-IVC-aggregated batch proof: `circuit` ({:bytecode … :abi …}), `witnesses` (base64 texts), `names`
   (the circuit names) and `enc` (:gz-b64 — the bytecode is compile-noir's base64 of gzipped ACIR, the host
   gunzips — or :b64, raw ACIR as base64). The host's answer: {:chonk-proof base64-text :chonk-vk base64-text},
   or its [proofFields proof vkBytes] tuple, which passes through"
  [circuit witnesses names enc]
  (let [v (value! [:prove :chonk circuit witnesses names (name enc)])]
    (if (map? v)
      {:chonk-proof (or (get v "chonk-proof") (get v "chonk_proof"))
       :chonk-vk (or (get v "chonk-vk") (get v "chonk_vk"))}
      v)))

;; ── proc: another program, run by the host (the native host, vs-load --host: aot/vs-bridge.h) ─────────────────────
(defn- -proc-opts
  "opts as the wire carries them: keys and keyword values as their names, an :env map's keys as strings"
  [opts]
  (reduce (fn [m [k v]]
            (assoc m (name k)
                   (cond (keyword? v) (name v)
                         (map? v) (reduce (fn [e [ek ev]] (assoc e (if (keyword? ek) (name ek) ek) ev)) {} v)
                         :else v)))
          {} opts))

(defn- -proc-end
  [v]
  {:id (long (get v "id")) :exit (long (get v "exit")) :out (get v "out") :err (get v "err")
   :signal (when (get v "signal") (long (get v "signal")))})

(defn proc-run
  "runs `argv` (a vector of strings; its first searched on the host's PATH) and waits for it: {:exit n :out s :err s
   :signal n}. `opts`: :cwd a host directory; :env a map of overrides over the host's environment (a nil value unsets);
   :in :inherit (default) | :null | :text with :in-text the bytes; :out / :err :inherit (default) | :capture | :null |
   :file with :out-file / :err-file a path. :out / :err hold the bytes of a :capture, else nil; an exit by signal reads
   128 + the signal, with :signal set. Throws `no host serves op family :proc` where no host runs programs."
  ([argv] (proc-run argv {}))
  ([argv opts] (-proc-end (value! [:proc :run (vec argv) (-proc-opts opts)]))))

(defn proc-spawn
  "starts `argv` as proc-run would and returns at once: the child's id, for proc-wait.
   `opts` as proc-run, plus :session true — the child is a new process group (launch.py's
   start_new_session); proc-kill and a SIGTERM/SIGHUP/SIGINT of this host reach the group."
  ([argv] (proc-spawn argv {}))
  ([argv opts] (long (get (value! [:proc :spawn (vec argv) (-proc-opts opts)]) "id"))))

(defn proc-wait
  "waits for the child `id` (nil: whichever spawned child ends first): proc-run's map, with its :id"
  [id]
  (-proc-end (value! [:proc :wait id])))

(defn proc-open
  "starts `argv` as proc-spawn does, with the streams `opts` names :pipe (any of :in :out :err — spawn only) open to this
   program while the child runs: {:id n :in h :out h :err h}, a piped stream's handle (else nil) in the net family's
   table — write the child's stdin with (net-write h data :text|:b64), read its stdout / stderr as it comes with
   (net-read h max :text|:b64) (nil at its end), close each with (net-close h); proc-wait reaps the child"
  [argv opts]
  (let [v (value! [:proc :spawn (vec argv) (-proc-opts opts)])
        h (fn [k] (when (get v k) (long (get v k))))]
    {:id (long (get v "id")) :in (h "in") :out (h "out") :err (h "err")}))

(defn proc-kill
  "sends signal `sig` (a number; nil: SIGKILL) to the spawned child `id`"
  ([id] (proc-kill id nil))
  ([id sig] (value! [:proc :kill id sig])))

;; the core's task loop (core.vs THE TASK LOOP, L15 C24) waits through the host's `timer` op when the host serves one —
;; under a Worker the wrapper's setTimeout, under Node its event loop, under the wasmtime host its bridge's selector —
;; so the host keeps filing the program's other events (an http request, a socket) during the wait; never a busy wait.
;; Published as the var-table key the loop reads (core.vs task-sleep!), as vs.interop publishes " vs-print-object"
(when (serves? :timer)
  (vs.core/rt-var-set! " vs-task-sleep" (fn [ms] (timer-wait ms))))
