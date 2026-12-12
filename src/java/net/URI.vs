(ns java.net.URI
  "java.net.URI — RFC 2396 URI references, the JDK's parser and accessors (UP1 A6b; java.net.URI.Parser ported).
   An instance is {:vs-type \"java.net.URI\" :string … :scheme … :ssp … :authority … :user-info … :host … :port …
   :upath … :query … :fragment …} — the raw (escaped) components, nil when absent, :port -1 when absent, :ssp only
   for an opaque URI; `toString` is the string parsed. The getX accessors decode each run of %XX escapes as UTF-8
   with replacement (URI.decode); getRawX answers the component as written. Positions in a URISyntaxException
   message count UTF-16 units, as the JDK's do. Also registered here, with the class they build: java.io.File's
   toURI and a java.nio.file.Path's toUri (the end of this file)."
  (:require [vs.interop :as i]
            [java.nio.charset.Charset :as cs]
            [java.net.URISyntaxException]
            [java.net.MalformedURLException]))

;; ── character classes (RFC 2396 §2; URI.java's L_/H_ masks) over one ASCII byte ───────────────────────────
(defn- alpha? [b] (or (and (>= b 65) (<= b 90)) (and (>= b 97) (<= b 122))))
(defn- digit? [b] (and (>= b 48) (<= b 57)))
(defn- alphanum? [b] (or (alpha? b) (digit? b)))
(defn- hex? [b] (or (digit? b) (and (>= b 65) (<= b 70)) (and (>= b 97) (<= b 102))))
(defn- hexv [b] (cond (digit? b) (- b 48) (and (>= b 65) (<= b 70)) (- b 55) (and (>= b 97) (<= b 102)) (- b 87) :else 0))
(defn- one-of? [b chars]
  (loop [k 0] (cond (= k (vs.core/byte-count chars)) false (= b (.charCodeAt chars k)) true :else (recur (inc k)))))
(defn- unreserved? [b] (or (alphanum? b) (one-of? b "-_.!~*'()")))
(defn- uric? [b] (or (unreserved? b) (one-of? b ";/?:@&=+$,[]")))
(defn- pchar? [b] (or (unreserved? b) (one-of? b ":@&=+$,")))
(defn- path? [b] (or (pchar? b) (= b 59) (= b 47)))
(defn- userinfo? [b] (or (unreserved? b) (one-of? b ";:&=+$,")))
(defn- reg-name? [b] (or (unreserved? b) (one-of? b "$,;:@&=+")))
(defn- server? [b] (or (userinfo? b) (alphanum? b) (= b 45) (one-of? b ".:@[]")))
(defn- server-pct? [b] (or (server? b) (= b 37)))
(defn- scheme? [b] (or (alpha? b) (digit? b) (= b 43) (= b 45) (= b 46)))

(defn- utf16-index
  "the UTF-16 position of byte `k` of the string `s` (a URISyntaxException counts chars)"
  [s k]
  (loop [j 0 u 0]
    (if (>= j k)
      u
      (let [b (.charCodeAt s j)]
        (cond (< b 128) (recur (inc j) (inc u))
              (< b 224) (recur (+ j 2) (inc u))
              (< b 240) (recur (+ j 3) (inc u))
              :else (recur (+ j 4) (+ u 2)))))))

(defn- fail [s reason k]
  (throw (i/construct "java.net.URISyntaxException" s reason (utf16-index s k))))

(defn- other-len
  "a visible non-US-ASCII character at byte `k` (URI.scanEscape: code point > 128, not a space char, not an ISO
   control) — its byte length; 0 for any other byte"
  [s k n]
  (let [b (.charCodeAt s k)]
    (if (< b 128)
      0
      (let [w (cond (< b 224) 2 (< b 240) 3 :else 4)
            c (if (<= (+ k w) n) (vs.core/rt-char-code (vs.core/byte-subs s k (+ k w))) 0)]
        (if (or (<= c 160) (= c 5760) (and (>= c 8192) (<= c 8202)) (= c 8232) (= c 8233) (= c 8239) (= c 8287)
                (= c 12288))
          0
          w)))))

(defn- scan-class
  "the first byte at or after `k` (before `n`) that is not of the class `ok?`; with `esc?`, %XX escapes and visible
   non-ASCII characters belong to it too, and a malformed escape fails"
  [s k n ok? esc?]
  (loop [p k]
    (if (>= p n)
      p
      (let [b (.charCodeAt s p)]
        (cond
          (and (< b 128) (ok? b)) (recur (inc p))
          (not esc?) p
          (= b 37) (if (and (<= (+ p 3) n) (hex? (.charCodeAt s (inc p))) (hex? (.charCodeAt s (+ p 2))))
                     (recur (+ p 3))
                     (fail s "Malformed escape pair" p))
          :else (let [w (other-len s p n)] (if (> w 0) (recur (+ p w)) p)))))))

(defn- check-class [s k n ok? esc? what]
  (let [p (scan-class s k n ok? esc?)]
    (if (< p n) (fail s (str "Illegal character in " what) p))))

(defn- scan-stop
  "URI.Parser.scan(start, end, err, stop): the first byte of `stop` at or after `k`, or `n`; -1 when a byte of `err`
   comes first"
  [s k n err stop]
  (loop [p k]
    (cond (>= p n) p
          (one-of? (.charCodeAt s p) err) -1
          (one-of? (.charCodeAt s p) stop) p
          :else (recur (inc p)))))

(defn- at? [s p n b] (and (< p n) (= b (.charCodeAt s p))))

;; ── the server authority: [userinfo@]host[:port] ─────────────────────────────────────────────────────────
(defn- parse-hostname
  "hostname = domainlabel [.] | 1*(domainlabel .) toplabel [.]: the end of the host, or a failure"
  [s k n]
  (loop [p k l -1]
    (let [q (scan-class s p n alphanum? false)]
      (if (<= q p)
        (do (if (and (< p n) (not (at? s p n 58))) (fail s "Illegal character in hostname" p))
            (if (< l 0) (fail s "Expected hostname" k))
            (if (and (> l k) (not (alpha? (.charCodeAt s l)))) (fail s "Illegal character in hostname" l))
            p)
        (let [q2 (scan-class s q n (fn [b] (or (alphanum? b) (= b 45))) false)]
          (if (and (> q2 q) (= 45 (.charCodeAt s (dec q2)))) (fail s "Illegal character in hostname" (dec q2)))
          (let [p2 q2]
            (if (at? s p2 n 46)
              (if (< (inc p2) n) (recur (inc p2) p) (recur (inc p2) p))
              (do (if (and (< p2 n) (not (at? s p2 n 58))) (fail s "Illegal character in hostname" p2))
                  (if (and (> p k) (not (alpha? (.charCodeAt s p)))) (fail s "Illegal character in hostname" p))
                  p2))))))))

(defn- ipv4-end
  "the end of a dotted-quad IPv4 address at `k` followed by the end or a `:`, else -1"
  [s k n]
  (loop [p k parts 0]
    (let [q (scan-class s p n digit? false)]
      (if (or (= q p) (> (- q p) 3) (> (parse-long (vs.core/byte-subs s p q)) 255))
        -1
        (cond (and (< parts 3) (at? s q n 46)) (recur (inc q) (inc parts))
              (and (= parts 3) (or (= q n) (at? s q n 58))) q
              :else -1)))))

(defn- parse-server
  "the server authority in [k, n): {:user-info :host :port}, or a failure"
  [s k n]
  (let [q (scan-stop s k n "/?#" "@")
        [ui p] (if (and (>= q k) (at? s q n 64))
                 (do (check-class s k q userinfo? true "user info") [(vs.core/byte-subs s k q) (inc q)])
                 [nil k])
        [host p] (if (at? s p n 91)
                   (let [q (scan-stop s (inc p) n "/?#" "]")]
                     (if (and (> q (inc p)) (at? s q n 93))
                       [(vs.core/byte-subs s p (inc q)) (inc q)]
                       (fail s "Expected closing bracket for IPv6 address" q)))
                   (let [q4 (ipv4-end s p n)
                         q (if (> q4 p) q4 (parse-hostname s p n))]
                     [(vs.core/byte-subs s p q) q]))
        [port p] (if (at? s p n 58)
                   (let [q (scan-stop s (inc p) n "" "/")]
                     (if (> q (inc p))
                       (do (check-class s (inc p) q digit? false "port number")
                           [(parse-long (vs.core/byte-subs s (inc p) q)) q])
                       [-1 (inc p)]))
                   [-1 p])]
    (if (< p n) (fail s "Expected port number" p))
    {:user-info ui :host host :port port}))

(defn- parse-authority
  "the authority in [k, n): server-based when it parses as one, else registry-based (host nil)"
  [s k n]
  (let [server-chars (= n (scan-class s k n (if (> (scan-stop s k n "" "]") k) server-pct? server?) true))
        reg-chars (= n (scan-class s k n reg-name? true))]
    (if (and reg-chars (not server-chars))
      {:authority (vs.core/byte-subs s k n) :host nil :port -1}
      (let [r (if server-chars
                (try (assoc (parse-server s k n) :authority (vs.core/byte-subs s k n))
                     (catch :default e (if reg-chars nil (throw e))))
                nil)]
        (cond (not (nil? r)) r
              reg-chars {:authority (vs.core/byte-subs s k n) :host nil :port -1}
              :else (fail s "Illegal character in authority" k))))))

(defn- parse-hierarchical [s k n]
  (let [[auth p] (if (and (at? s k n 47) (at? s (inc k) n 47))
                   (let [p (+ k 2) q (scan-stop s p n "" "/?#")]
                     (cond (> q p) [(parse-authority s p q) q]
                           (< q n) [nil p]
                           :else (fail s "Expected authority" p)))
                   [nil k])
        q (scan-stop s p n "" "?#")]
    (check-class s p q path? true "path")
    (let [m (merge {:authority nil :user-info nil :host nil :port -1} auth {:upath (vs.core/byte-subs s p q)})]
      (if (at? s q n 63)
        (let [q2 (scan-stop s (inc q) n "" "#")]
          (check-class s (inc q) q2 uric? true "query")
          [(assoc m :query (vs.core/byte-subs s (inc q) q2)) q2])
        [m q]))))

(defn -parse
  "the URI fields of the string `s`, or java.net.URISyntaxException"
  [s]
  (let [n (vs.core/byte-count s)
        p (scan-stop s 0 n "/?#" ":")
        [m p] (if (and (>= p 0) (at? s p n 58))
                (do (if (= p 0) (fail s "Expected scheme name" 0))
                    (check-class s 0 1 alpha? false "scheme name")
                    (check-class s 1 p scheme? false "scheme name")
                    (let [sch (vs.core/byte-subs s 0 p) p (inc p)]
                      (if (at? s p n 47)
                        (let [[m q] (parse-hierarchical s p n)] [(assoc m :scheme sch) q])
                        (let [q (scan-stop s p n "" "#")]
                          (if (<= q p) (fail s "Expected scheme-specific part" p))
                          (check-class s p q uric? true "opaque part")
                          [{:scheme sch :ssp (vs.core/byte-subs s p q) :port -1} q]))))
                (parse-hierarchical s 0 n))
        m (if (at? s p n 35)
            (do (check-class s (inc p) n uric? true "fragment") (assoc m :fragment (vs.core/byte-subs s (inc p) n)))
            (if (< p n) (fail s "Expected end of URI" p) m))]
    (merge {:vs-type "java.net.URI" :string s :scheme nil :ssp nil :authority nil :user-info nil :host nil
            :port -1 :upath nil :query nil :fragment nil}
           m)))

;; ── decoding and quoting ─────────────────────────────────────────────────────────────────────────────────
(defn -decode
  "URI.decode: each run of %XX escapes decoded as UTF-8 (malformed bytes replaced); nil stays nil"
  [s]
  (if (or (nil? s) (nil? (vs.core/byte-index-of s "%")))
    s
    (let [n (vs.core/byte-count s)]
      (loop [k 0 run 0 out []]
        (cond
          (>= k n) (apply str (if (< run k) (conj out (vs.core/byte-subs s run k)) out))
          (= 37 (.charCodeAt s k))
            (let [[bs j] (loop [j k acc []]
                           (if (and (< (+ j 2) n) (= 37 (.charCodeAt s j)))
                             (recur (+ j 3) (conj acc (vs.core/byte (+ (* 16 (hexv (.charCodeAt s (inc j))))
                                                                (hexv (.charCodeAt s (+ j 2)))))))
                             [(apply bytes acc) j]))]
              (if (= j k)
                (recur (inc k) run out)                               ;; an incomplete escape stays as written
                (recur j j (conj (if (< run k) (conj out (vs.core/byte-subs s run k)) out) (cs/-decode "UTF-8" bs)))))
          :else (recur (inc k) run out))))))

(defn- quote-in
  "URI.quote: every US-ASCII byte of `s` outside the class `ok?` as %XX; a non-ASCII space or control character as
   its UTF-8 %XX escapes when `esc?` (other characters stay)"
  [s ok? esc?]
  (let [n (vs.core/byte-count s)]
    (loop [k 0 out []]
      (if (>= k n)
        (apply str out)
        (let [b (.charCodeAt s k)]
          (cond
            (< b 128) (recur (inc k) (conj out (if (ok? b) (vs.core/byte-subs s k (inc k))
                                                 (let [h (bit-shift-right b 4) l (bit-and b 15)]
                                                   (str "%" (vs.core/byte-subs cs/-hex h (inc h)) (vs.core/byte-subs cs/-hex l (inc l)))))))
            :else (let [w (cond (< b 224) 2 (< b 240) 3 :else 4)
                        e (min n (+ k w))
                        ch (vs.core/byte-subs s k e)]
                    (recur e (conj out (if (and esc? (= 0 (other-len s k n)))
                                         (apply str (map (fn [j] (let [x (.charCodeAt ch j) h (bit-shift-right x 4)
                                                                       l (bit-and x 15)]
                                                                   (str "%" (vs.core/byte-subs cs/-hex h (inc h)) (vs.core/byte-subs cs/-hex l (inc l)))))
                                                         (range (vs.core/byte-count ch))))
                                         ch))))))))))

;; UnixUriUtils.toUri's quoting: every byte outside the RFC 2396 path characters (non-ASCII bytes included) as %XX
(defn -escape-path [p]
  (apply str (map (fn [k] (let [b (.charCodeAt p k)]
                            (if (and (< b 128) (path? b))
                              (vs.core/byte-subs p k (inc k))
                              (let [h (bit-shift-right b 4) l (bit-and b 15)]
                                (str "%" (vs.core/byte-subs cs/-hex h (inc h)) (vs.core/byte-subs cs/-hex l (inc l)))))))
                  (range (vs.core/byte-count p)))))

;; ── construction ─────────────────────────────────────────────────────────────────────────────────────────
(defn- build
  "URI.toString(scheme, opaque, authority, userInfo, host, port, path, query, fragment): the quoted string"
  [scheme opaque authority user-info host port path query fragment]
  (str (if (nil? scheme) "" (str scheme ":"))
       (if (not (nil? opaque))
         (quote-in opaque uric? true)
         (str (cond (not (nil? host))
                      (str "//" (if (nil? user-info) "" (str (quote-in user-info userinfo? true) "@"))
                           (if (and (not (nil? (vs.core/byte-index-of host ":")))
                                    (not (clojure.string/starts-with? host "["))
                                    (not (clojure.string/ends-with? host "]")))
                             (str "[" host "]") host)
                           (if (= port -1) "" (str ":" port)))
                    (not (nil? authority)) (str "//" (quote-in authority (fn [b] (or (reg-name? b) (server? b))) true))
                    :else "")
              (if (nil? path) "" (quote-in path path? true))
              (if (nil? query) "" (str "?" (quote-in query uric? true)))))
       (if (nil? fragment) "" (str "#" (quote-in fragment uric? true)))))

(defn- check-path [s scheme path]
  (if (and (not (nil? scheme)) (not (nil? path)) (> (vs.core/byte-count path) 0) (not= 47 (.charCodeAt path 0)))
    (throw (i/construct "java.net.URISyntaxException" s "Relative path in absolute URI"))))

(defn -of-string
  "the URI the components of the map `m` spell (a resolve or relativize result), re-read through the parser"
  [m]
  (-parse (str (if (nil? (get m :scheme)) "" (str (get m :scheme) ":"))
               (if (nil? (get m :authority)) "" (str "//" (get m :authority)))
               (or (get m :upath) "")
               (if (nil? (get m :query)) "" (str "?" (get m :query)))
               (if (nil? (get m :fragment)) "" (str "#" (get m :fragment))))))

(defn create
  "URI/create: the URI of `s`; a syntax error is java.lang.IllegalArgumentException carrying its message"
  [s]
  (try (-parse s)
       (catch :default e
         (if (i/instance-of? "java.net.URISyntaxException" e)
           (throw (i/throwable "java.lang.IllegalArgumentException" (get e :message) e))
           (throw e)))))

;; ── normalize / resolve / relativize (URI.java's RFC 2396 §5.2 with the JDK's deviations) ───────────────────
(defn -normalize-path
  "URI.normalize(String): `.` segments dropped, each `x/..` pair dropped, redundant slashes collapsed, a leading
   `./` added when the first segment would read as a scheme"
  [ps]
  (if (or (nil? ps) (= ps ""))
    ps
    (let [abs? (= 47 (.charCodeAt ps 0))
          parts (clojure.string/split ps #"/")
          ;; segments, each [name followed-by-slash?]; empty names come from redundant slashes
          segs (loop [xs (vec parts) k 0 out []]
                 (if (>= k (count xs))
                   out
                   (let [nm (nth xs k)]
                     (recur xs (inc k) (if (= nm "") out (conj out [nm true]))))))
          segs (if (and (> (count segs) 0) (not (clojure.string/ends-with? ps "/")))
                 (assoc segs (dec (count segs)) [(first (peek segs)) false])
                 segs)
          kept (loop [k 0 out []]
                 (if (>= k (count segs))
                   out
                   (let [[nm sl] (nth segs k)]
                     (cond (= nm ".") (recur (inc k) out)
                           (and (= nm "..") (> (count out) 0) (not= ".." (first (peek out))))
                             (recur (inc k) (pop out))
                           :else (recur (inc k) (conj out [nm sl]))))))
          ;; a removed last segment leaves the slash after the one before it
          kept (if (and (> (count kept) 0) (< (count kept) (count segs)) (not (second (peek kept)))
                        (not= (first (peek segs)) (first (peek kept))))
                 kept kept)
          body (apply str (map (fn [[nm sl]] (if sl (str nm "/") nm)) kept))
          body (if (and (not abs?) (> (count kept) 0) (not (nil? (vs.core/byte-index-of (first (first kept)) ":"))))
                 (str "./" body) body)]
      (str (if abs? "/" "") body))))

(defn- resolve-path [base child absolute?]
  (let [i (vs.core/byte-last-index-of base "/")
        path (cond (= child "") (if (nil? i) "" (vs.core/byte-subs base 0 (inc i)))
                   (or (not (nil? i)) (not absolute?)) (str (if (nil? i) "" (vs.core/byte-subs base 0 (inc i))) child)
                   :else (str "/" child))]
    (-normalize-path path)))

(defn -resolve [base child]
  (cond
    (or (nil? (get child :upath)) (nil? (get base :upath))) child
    (and (nil? (get child :scheme)) (nil? (get child :authority)) (= "" (get child :upath))
         (not (nil? (get child :fragment))) (nil? (get child :query)))
      (if (= (get base :fragment) (get child :fragment)) base (-of-string (assoc base :fragment (get child :fragment))))
    (not (nil? (get child :scheme))) child
    :else
      (-of-string
        (merge {:scheme (get base :scheme) :query (get child :query) :fragment (get child :fragment)}
               (if (nil? (get child :authority))
                 {:authority (get base :authority)
                  :upath (if (and (> (vs.core/byte-count (get child :upath)) 0) (= 47 (.charCodeAt (get child :upath) 0)))
                          (get child :upath)
                          (resolve-path (get base :upath) (get child :upath) (not (nil? (get base :scheme)))))}
                 {:authority (get child :authority) :upath (get child :upath)})))))

(defn -relativize [base child]
  (if (or (nil? (get child :upath)) (nil? (get base :upath))
          (not= (clojure.string/lower-case (or (get base :scheme) "")) (clojure.string/lower-case (or (get child :scheme) "")))
          (not= (get base :authority) (get child :authority)))
    child
    (let [bp (-normalize-path (get base :upath))
          cp (-normalize-path (get child :upath))
          bp (if (or (= bp cp) (clojure.string/ends-with? bp "/")) bp (str bp "/"))]
      (if (and (not= bp cp) (not (clojure.string/starts-with? cp bp)))
        child
        (-of-string {:upath (if (= bp cp) "" (vs.core/byte-subs cp (vs.core/byte-count bp))) :query (get child :query)
                     :fragment (get child :fragment)})))))

(defn- as-uri [x] (if (string? x) (create x) x))

(defn- raw-ssp [u]
  (if (not (nil? (get u :ssp)))
    (get u :ssp)
    (let [s (get u :string)
          a (if (nil? (get u :scheme)) 0 (inc (vs.core/byte-count (get u :scheme))))
          b (if (nil? (get u :fragment)) (vs.core/byte-count s) (- (vs.core/byte-count s) (inc (vs.core/byte-count (get u :fragment)))))]
      (vs.core/byte-subs s a b))))

(defn- ascii-string
  "toASCIIString: every non-US-ASCII character of the string as its UTF-8 %XX escapes"
  [s]
  (apply str (map (fn [ch] (if (< (int ch) 128) ch (let [u (str ch)]   ;; a char's UTF-8 bytes (UP1 A1: ch is a char)
                                                      (apply str (map (fn [j] (let [x (.charCodeAt u j)
                                                                                    h (bit-shift-right x 4)
                                                                                    l (bit-and x 15)]
                                                                                (str "%" (vs.core/byte-subs cs/-hex h (inc h))
                                                                                     (vs.core/byte-subs cs/-hex l (inc l)))))
                                                                      (range (vs.core/byte-count u)))))))
                  (seq s))))

(i/register-class! "java.net.URI"
  {:super "java.lang.Object" :interfaces ["java.lang.Comparable" "java.io.Serializable"]
   :ctor (fn
           ([s] (-parse s))
           ([scheme ssp fragment]
            (-parse (build scheme ssp nil nil nil -1 nil nil fragment)))
           ([scheme host path fragment]
            (let [s (build scheme nil nil nil host -1 path nil fragment)] (check-path s scheme path) (-parse s)))
           ([scheme authority path query fragment]
            (let [s (build scheme nil authority nil nil -1 path query fragment)] (check-path s scheme path) (-parse s)))
           ([scheme user-info host port path query fragment]
            (let [s (build scheme nil nil user-info host port path query fragment)] (check-path s scheme path) (-parse s))))
   :methods {"getScheme"                (fn [this] (get this :scheme))
             "getRawSchemeSpecificPart" (fn [this] (raw-ssp this))
             "getSchemeSpecificPart"    (fn [this] (-decode (raw-ssp this)))
             "getRawAuthority"          (fn [this] (get this :authority))
             "getAuthority"             (fn [this] (-decode (get this :authority)))
             "getRawUserInfo"           (fn [this] (get this :user-info))
             "getUserInfo"              (fn [this] (-decode (get this :user-info)))
             "getHost"                  (fn [this] (get this :host))
             "getPort"                  (fn [this] (get this :port))
             "getRawPath"               (fn [this] (get this :upath))
             "getPath"                  (fn [this] (-decode (get this :upath)))
             "getRawQuery"              (fn [this] (get this :query))
             "getQuery"                 (fn [this] (-decode (get this :query)))
             "getRawFragment"           (fn [this] (get this :fragment))
             "getFragment"              (fn [this] (-decode (get this :fragment)))
             "isAbsolute"               (fn [this] (not (nil? (get this :scheme))))
             "isOpaque"                 (fn [this] (nil? (get this :upath)))
             "toString"                 (fn [this] (get this :string))
             "toASCIIString"            (fn [this] (ascii-string (get this :string)))
             "normalize"                (fn [this] (if (nil? (get this :upath))
                                                     this
                                                     (let [np (-normalize-path (get this :upath))]
                                                       (if (= np (get this :upath)) this (-of-string (assoc this :upath np))))))
             "resolve"                  (fn [this x] (-resolve this (as-uri x)))
             "relativize"               (fn [this x] (-relativize this (as-uri x)))
             "parseServerAuthority"     (fn [this]
                                          (if (or (nil? (get this :authority)) (not (nil? (get this :host))))
                                            this
                                            (throw (i/construct "java.net.URISyntaxException" (get this :string)
                                                                "Illegal character in authority"))))
             "toURL"                    (fn [this]
                                          (if (nil? (get this :scheme))
                                            (i/throw! "java.lang.IllegalArgumentException" "URI is not absolute")
                                            (i/construct "java.net.URL" (get this :string))))
             "equals"                   (fn [this o] (and (map? o) (= "java.net.URI" (get o :vs-type))
                                                          (= (clojure.string/lower-case (or (get this :scheme) ""))
                                                             (clojure.string/lower-case (or (get o :scheme) "")))
                                                          (= (dissoc this :string :scheme) (dissoc o :string :scheme))))
             "hashCode"                 (fn [this] (vs.core/byte-count (get this :string)))
             "compareTo"                (fn [this o] (compare (get this :string) (get o :string)))}})

;; ── the methods of other classes that build a URI ────────────────────────────────────────────────────────
;; Each is registered here, with the class it builds (a second registration of its class; register-class! merges):
;; java.io.File and java.nio.file.Path need no require of this file, and a program that calls .toURI / .toUri loads
;; it by the method's name. The receiver is reached through its own methods only.
(defn -slashify
  "java.io.File.slashify: the path with a leading /, and a trailing / when it names a directory"
  [p dir?]
  (let [p (if (clojure.string/starts-with? p "/") p (str "/" p))]
    (if (and dir? (not (clojure.string/ends-with? p "/"))) (str p "/") p)))

(i/register-class! "java.io.File"
  {:methods {"toURI" (fn [this]
                       (let [af (i/invoke this "getAbsoluteFile")
                             sp (-slashify (i/invoke af "getPath") (i/invoke af "isDirectory"))]
                         (i/construct "java.net.URI" "file" nil (if (clojure.string/starts-with? sp "//") (str "//" sp) sp)
                                      nil)))}})

;; UnixUriUtils.toUri: file:// + the absolute path, escaped, with a trailing / for a directory
(i/register-class! "sun.nio.fs.UnixPath"
  {:methods {"toUri" (fn [this]
                       (let [ap (i/invoke this "toAbsolutePath")
                             e (-escape-path (i/invoke ap "toString"))
                             dir (if (clojure.string/ends-with? e "/") false (i/invoke (i/invoke ap "toFile") "isDirectory"))]
                         (i/construct "java.net.URI" (str "file://" e (if dir "/" "")))))}})
