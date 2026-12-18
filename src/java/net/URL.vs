(ns java.net.URL
  "java.net.URL — the JDK's URL parser and accessors (UP1 A6b; java.net.URL + URLStreamHandler.parseURL). An
   instance is {:vs-type \"java.net.URL\" :protocol … :host … :port … :authority … :user-info … :upath … :query …
   :ref …}; the protocol is lower case. Known protocols are the JDK's handlers (http https ftp file jar mailto jrt);
   another is MalformedURLException `unknown protocol: x`, none `no protocol: spec`. openStream reads a file: URL
   (java.io.FileInputStream); there is no network, so any other protocol is java.net.UnknownHostException. Also
   registered here, with the class it builds: java.io.File's toURL (the end of this file)." {:vs/lang true}
  (:require [vs.interop :as i]
            [clojure.string :as s]
            [java.net.MalformedURLException]
            [java.net.UnknownHostException]
            [java.net.URI]))

(def -handlers #{"http" "https" "ftp" "file" "jar" "mailto" "jrt"})
(def -default-ports {"http" 80 "https" 443 "ftp" 21})

(defn- valid-protocol? [p]
  (and (> (count p) 0)
       (let [b (.charCodeAt p 0)] (or (and (>= b 65) (<= b 90)) (and (>= b 97) (<= b 122))))
       (every? (fn [ch] (let [b (int ch)]
                          (or (and (>= b 65) (<= b 90)) (and (>= b 97) (<= b 122)) (and (>= b 48) (<= b 57))
                              (= b 46) (= b 43) (= b 45))))
               (seq p))))

(defn- index-from [st c from]
  (let [j (s/index-of (subs st from) c)] (if (nil? j) -1 (+ from j))))

(defn- parse-port [hp spec]
  (if (> (count hp) 0)
    (let [n (parse-long hp)]
      (if (nil? n)
        (throw (i/throwable "java.net.MalformedURLException" (str "For input string: \"" hp "\"")))
        n))
    -1))

(defn- parse-rest
  "URLStreamHandler.parseURL over spec[start, limit): {:host :port :authority :user-info :upath :query}"
  [spec start limit]
  (let [qs (index-from spec "?" start)
        [query limit] (if (and (>= qs 0) (< qs limit)) [(subs spec (inc qs) limit) qs] [nil limit])
        auth? (and (<= start (- limit 2)) (= "//" (subs spec start (+ start 2)))
                   (not (and (<= start (- limit 4)) (= "////" (subs spec start (+ start 4))))))
        m (if auth?
            (let [a0 (+ start 2)
                  i (let [k (index-from spec "/" a0)] (if (or (< k 0) (> k limit)) limit k))
                  authority (subs spec a0 i)
                  at (s/index-of authority "@")
                  [ui host] (cond (nil? at) [nil authority]
                                  (not= at (s/last-index-of authority "@")) [nil nil]
                                  :else [(subs authority 0 at) (subs authority (inc at))])
                  [host port] (cond
                                (nil? host) ["" -1]
                                (s/starts-with? host "[")
                                  (let [e (s/index-of host "]")]
                                    (if (or (nil? e) (<= e 2))
                                      (i/throw! "java.net.MalformedURLException" (str "Invalid authority field: " authority))
                                      [(subs host 0 (inc e))
                                       (if (and (> (count host) (inc e)) (= ":" (subs host (inc e) (+ e 2))))
                                         (parse-port (subs host (+ e 2)) spec)
                                         -1)]))
                                :else (let [c (s/index-of host ":")]
                                        (if (nil? c) [host -1] [(subs host 0 c) (parse-port (subs host (inc c)) spec)])))]
              {:authority authority :user-info ui :host host :port port :start i})
            {:authority nil :user-info nil :host "" :port -1 :start start})
        st (get m :start)
        path (cond (< st limit) (if (= "/" (subs spec st (inc st)))
                                  (subs spec st limit)
                                  (str (if (nil? (get m :authority)) "" "/") (subs spec st limit)))
                   :else "")]
    (assoc (dissoc m :start) :upath path :query query)))

(defn -parse
  "the URL of the string `spec` (MalformedURLException when it names no protocol or an unknown one)"
  [spec]
  (let [lim0 (count spec)
        limit (loop [l lim0] (if (and (> l 0) (<= (.charCodeAt spec (dec l)) 32)) (recur (dec l)) l))
        start (loop [k 0] (if (and (< k limit) (<= (.charCodeAt spec k) 32)) (recur (inc k)) k))
        start (if (and (<= (+ start 4) limit) (= "url:" (s/lower-case (subs spec start (+ start 4))))) (+ start 4) start)
        colon (loop [k start]
                (cond (or (>= k limit) (= 47 (.charCodeAt spec k)) (= 35 (.charCodeAt spec k))) -1
                      (= 58 (.charCodeAt spec k)) k
                      :else (recur (inc k))))
        proto (if (< colon 0) nil (let [p (s/lower-case (subs spec start colon))] (if (valid-protocol? p) p nil)))]
    (if (nil? proto) (i/throw! "java.net.MalformedURLException" (str "no protocol: " spec)))
    (if (not (contains? -handlers proto)) (i/throw! "java.net.MalformedURLException" (str "unknown protocol: " proto)))
    (let [start (inc colon)
          h (index-from spec "#" start)
          [ref limit] (if (and (>= h 0) (< h limit)) [(subs spec (inc h) limit) h] [nil limit])]
      (merge {:vs-type "java.net.URL" :protocol proto :ref ref} (parse-rest spec start limit)))))

(defn -of
  "URL(protocol, host, port, file): host and file as given (an IPv6 host bracketed), no parsing of the host"
  [protocol host port file]
  (let [proto (s/lower-case protocol)
        host (if (and (not (nil? host)) (not (nil? (s/index-of host ":"))) (not (s/starts-with? host "[")))
               (str "[" host "]") host)
        h (s/index-of file "#")
        ref (if (nil? h) nil (subs file (inc h)))
        file (if (nil? h) file (subs file 0 h))
        q (s/last-index-of file "?")]
    (if (< port -1) (i/throw! "java.net.MalformedURLException" (str "Invalid port number :" port)))
    (if (not (contains? -handlers proto)) (i/throw! "java.net.MalformedURLException" (str "unknown protocol: " proto)))
    {:vs-type "java.net.URL" :protocol proto :host host :port port
     :authority (if (nil? host) nil (if (= port -1) host (str host ":" port)))
     :user-info nil :upath (if (nil? q) file (subs file 0 q)) :query (if (nil? q) nil (subs file (inc q))) :ref ref}))

(defn -external-form
  "URLStreamHandler.toExternalForm"
  [u]
  (str (get u :protocol) ":"
       (let [a (get u :authority)] (if (or (nil? a) (= a "")) "" (str "//" a)))
       (or (get u :upath) "")
       (if (nil? (get u :query)) "" (str "?" (get u :query)))
       (if (nil? (get u :ref)) "" (str "#" (get u :ref)))))

;; THE CARRIED RESOURCES: a library's resource the program names by literal, carried in by the compile (vs.main.build
;; carried-resources) — the jar's entry, as the JVM reads a dependency's resource out of its jar. A run preopens only the
;; working directory at / (the run contract), so a library root elsewhere on the host is not readable from the program;
;; the compile, which reads the roots, carries the text. Name -> text.
(def -carried (atom {}))

(defn -carry!
  "adds the carried resources m (name -> text) to the program's table; nil"
  [m]
  (swap! -carried merge m)
  nil)

(defn -carried-url
  "the jar: URL of the carried resource n (its entry name after !/), or nil when none is carried"
  [n]
  (when (contains? (deref -carried) n) (-of "jar" "" -1 (str "file:/vs-carried.jar!/" n))))

(defn- -carried-text [u]
  (let [p (or (get u :upath) "") k (s/index-of p "!/")]
    (when k (get (deref -carried) (subs p (+ k 2))))))

(i/register-class! "java.net.URL"
  {:super "java.lang.Object" :interfaces ["java.io.Serializable"]
   :ctor (fn
           ([spec] (if (nil? spec) (i/throw! "java.net.MalformedURLException" "Cannot invoke \"String.length()\" because \"spec\" is null")
                     (-parse spec)))
           ([context spec] (if (nil? context) (-parse spec)
                             (-parse (i/invoke (i/invoke (i/invoke context "toURI") "resolve" spec) "toString"))))
           ([protocol host file] (-of protocol host -1 file))
           ([protocol host port file] (-of protocol host port file)))
   :methods {"getProtocol"    (fn [this] (get this :protocol))
             "getHost"        (fn [this] (or (get this :host) ""))
             "getPort"        (fn [this] (get this :port))
             "getDefaultPort" (fn [this] (get -default-ports (get this :protocol) -1))
             "getAuthority"   (fn [this] (get this :authority))
             "getUserInfo"    (fn [this] (get this :user-info))
             "getPath"        (fn [this] (get this :upath))
             "getQuery"       (fn [this] (get this :query))
             "getFile"        (fn [this] (str (get this :upath) (if (nil? (get this :query)) "" (str "?" (get this :query)))))
             "getRef"         (fn [this] (get this :ref))
             "toExternalForm" (fn [this] (-external-form this))
             "toString"       (fn [this] (-external-form this))
             "toURI"          (fn [this] (i/construct "java.net.URI" (-external-form this)))
             "sameFile"       (fn [this o] (= (dissoc this :ref) (dissoc o :ref)))
             "equals"         (fn [this o] (= this o))
             "hashCode"       (fn [this] (count (-external-form this)))
             "openStream"     (fn [this]
                                (let [t (when (= "jar" (get this :protocol)) (-carried-text this))]
                                  (cond
                                    (= "file" (get this :protocol))
                                    (i/construct "java.io.FileInputStream" (java.net.URI/-decode (get this :upath)))
                                    (not (nil? t)) (i/construct "java.io.ByteArrayInputStream" t)
                                    :else (i/throw! "java.net.UnknownHostException" (or (get this :host) "")))))}})

;; java.io.File.toURL builds a URL, so it is registered here (a second registration of java.io.File; register-class!
;; merges): File needs no require of this file, and a program that calls .toURL loads it by the method's name
(i/register-class! "java.io.File"
  {:methods {"toURL" (fn [this]
                       (let [af (i/invoke this "getAbsoluteFile")]
                         (-of "file" "" -1 (java.net.URI/-slashify (i/invoke af "getPath") (i/invoke af "isDirectory")))))}})
