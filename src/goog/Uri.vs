(ns goog.Uri
  "goog.Uri — Closure's URI class (CLJSJ, docs/cljs-compat/design.md §2.2): bidi reads a path through it
   ((.getPath (goog.Uri. s))), reitit.frontend reads and rewrites one ((goog.Uri/parse path), (.getQueryData uri),
   (.setQueryData uri q), (.toString uri)), reitit's history reads a link's parts. A Uri is a box of class goog.Uri
   (mutable, as Closure's is: a setter changes it in place and answers it) holding scheme, user info, domain, port,
   path, a goog.Uri.QueryData and fragment. Closure's rules throughout:
   - the split is goog.uri.utils.split's grammar, walked by hand (the regex engine has no lookahead): a scheme is a
     non-empty run with no : / ? # . before a ':'; an authority after '//' runs to \\ / ? # and splits at its last '@'
     (user info) and at a trailing ':' + digits (the port);
   - parts are decoded as they are set: scheme, domain and path with decodeURI keeping %25, user info and fragment
     with decodeURIComponent; the query stays encoded inside its QueryData;
   - toString re-encodes: encodeURI, then the characters each part may not hold as %xx (scheme and user info # / ? @,
     an absolute path # ?, a relative path # ? :, a fragment #), double-encoded %25xx folded back, the domain with
     encodeURIComponent." {:vs/lang true}
  (:require [vs.cljs :as j]
            [js.globals :as g]
            [goog.Uri.QueryData :as qd]))

(defn- index-of-any
  "the first index at or after `from` in s of a character among `cs`, else (count s)"
  [s cs from]
  (let [n (count s)]
    (loop [i from]
      (cond (>= i n) n
            (clojure.string/includes? cs (subs s i (inc i))) i
            :else (recur (inc i))))))

(defn- digits? [s]
  (and (> (.-length s) 0)
       (loop [i 0] (cond (>= i (.-length s)) true
                         (let [c (.charCodeAt s i)] (and (>= c 48) (<= c 57))) (recur (inc i))
                         :else false))))

(defn split-parts
  "goog.uri.utils.split of `s`: {:scheme :user-info :domain :port :path :query :fragment}, absent parts nil"
  [s]
  (let [colon (index-of-any s ":/?#." 0)
        scheme (if (and (> colon 0) (< colon (count s)) (= ":" (subs s colon (inc colon)))) (subs s 0 colon) nil)
        rest-s (if (nil? scheme) s (subs s (inc colon)))
        auth? (clojure.string/starts-with? rest-s "//")
        auth-end (if auth? (index-of-any rest-s "\\/?#" 2) 0)
        authority (if auth? (subs rest-s 2 auth-end) nil)
        after (subs rest-s auth-end)
        q (index-of-any after "?#" 0)
        path (subs after 0 q)
        tail (subs after q)
        h (index-of-any tail "#" 0)
        query (if (clojure.string/starts-with? tail "?") (subs tail 1 h) nil)
        fragment (if (< h (count tail)) (subs tail (inc h)) nil)
        at (if (nil? authority) nil (clojure.string/last-index-of authority "@"))
        user-info (if (nil? at) nil (subs authority 0 at))
        host-port (if (nil? authority) nil (if (nil? at) authority (subs authority (inc at))))
        pc (if (nil? host-port) nil (clojure.string/last-index-of host-port ":"))
        port? (and (not (nil? pc)) (digits? (subs host-port (inc pc))))]
    {:scheme scheme :user-info user-info
     :domain (if (nil? host-port) nil (if port? (subs host-port 0 pc) host-port))
     :port (if port? (j/parse-int (subs host-port (inc pc)) 10) nil)
     :path (if (= "" path) nil path) :query query :fragment fragment}))

(defn- decode-keeping-25 [s] (g/decode-uri (clojure.string/replace s "%25" "%2525")))   ; decodeOrEmpty_(s, true)
(defn- decode-or-empty [s] (if (or (nil? s) (= "" s)) "" (g/decode-uri-component s)))

(def -hex "0123456789abcdef")
(defn- encode-chars
  "s with each character of `cs` as %xx (Closure's encodeChar_, lower-case hex)"
  [s cs]
  (let [n (count s)]
    (loop [i 0 out ""]
      (if (>= i n)
        out
        (let [ch (subs s i (inc i))]
          (recur (inc i)
                 (if (clojure.string/includes? cs ch)
                   (let [c (.charCodeAt ch 0) hi (bit-and (bit-shift-right c 4) 15) lo (bit-and c 15)]
                     (str out "%" (subs -hex hi (inc hi)) (subs -hex lo (inc lo))))
                   (str out ch))))))))

(defn- hex-digit? [ch] (clojure.string/includes? "0123456789abcdefABCDEF" ch))
(defn- remove-double-encoding
  "%25xx (an escape encodeURI escaped again) back to %xx"
  [s]
  (let [n (count s)]
    (loop [i 0 out ""]
      (cond (>= i n) out
            (and (<= (+ i 5) n) (= "%25" (subs s i (+ i 3)))
                 (hex-digit? (subs s (+ i 3) (+ i 4))) (hex-digit? (subs s (+ i 4) (+ i 5))))
              (recur (+ i 3) (str out "%"))
            :else (recur (inc i) (str out (subs s i (inc i))))))))

(defn- encode-special [s cs remove-double?]
  (let [e (encode-chars (g/encode-uri s) cs)]
    (if remove-double? (remove-double-encoding e) e)))

(defn- part [u k] (j/get-prop u k))

(defn uri->string
  "goog.Uri's toString"
  [u]
  (let [scheme (part u "vsScheme") domain (part u "vsDomain") user (part u "vsUserInfo") port (part u "vsPort")
        path (part u "vsPath") query (qd/query->string (part u "vsQueryData")) fragment (part u "vsFragment")]
    (str (if (= "" scheme) "" (str (encode-special scheme "#/?@" true) ":"))
         (if (or (not (= "" domain)) (= scheme "file"))
           (str "//" (if (= "" user) "" (str (encode-special user "#/?@" true) "@"))
                (remove-double-encoding (g/encode-uri-component domain))
                (if (nil? port) "" (str ":" (j/to-str port))))
           "")
         (if (= "" path)
           ""
           (str (if (and (not (= "" domain)) (not (clojure.string/starts-with? path "/"))) "/" "")
                (encode-special path (if (clojure.string/starts-with? path "/") "#?" "#?:") true)))
         (if (= "" query) "" (str "?" query))
         (if (= "" fragment) "" (str "#" (encode-special fragment "#" false))))))

(defn- text-of [x]
  (cond (nil? x) ""
        (string? x) x
        (and (map? x) (string? (get x :vs-type))) (j/to-str (j/invoke x "toString"))   ; a Uri, a Location: its text
        :else (j/to-str x)))

(defn make
  "a Uri of `x` — text, another Uri (copied), a Location — parsed and decoded as Closure's constructor does"
  [x]
  (let [p (split-parts (text-of x))
        scheme (decode-keeping-25 (or (:scheme p) ""))]
    (j/make-box "goog.Uri"
                [["vsScheme" (if (clojure.string/ends-with? scheme ":") (subs scheme 0 (dec (count scheme))) scheme)]
                 ["vsUserInfo" (decode-or-empty (:user-info p))]
                 ["vsDomain" (decode-keeping-25 (or (:domain p) ""))]
                 ["vsPort" (:port p)]
                 ["vsPath" (decode-keeping-25 (or (:path p) ""))]
                 ["vsQueryData" (qd/make (or (:query p) ""))]
                 ["vsFragment" (decode-or-empty (:fragment p))]])))

(defn parse "goog.Uri.parse: a Uri of `x`" [x & _] (make x))

(defn- set-part! [u k v] (j/set-prop! u k v) u)
(defn- port-of [p]
  (if (or (nil? p) (= "" p) (= 0 p) (false? p))
    nil
    (let [n (j/to-number p)]
      (if (or (j/nan? n) (< n 0)) (throw (j/js-error "js.Error" (str "Bad port number " p))) n))))
(defn- query-data-of [q decoded?]
  (if (qd/query-data? q) q (qd/make (if decoded? (j/to-str q) (encode-special (j/to-str q) "#" false)))))

(j/register-class! "goog.Uri"
  {:super "js.Object"
   :methods {"getScheme" (fn [u] (part u "vsScheme")) "getUserInfo" (fn [u] (part u "vsUserInfo"))
             "getDomain" (fn [u] (part u "vsDomain")) "getPort" (fn [u] (part u "vsPort"))
             "getPath" (fn [u] (part u "vsPath")) "getFragment" (fn [u] (part u "vsFragment"))
             "getQuery" (fn [u] (qd/query->string (part u "vsQueryData")))
             "getEncodedQuery" (fn [u] (qd/query->string (part u "vsQueryData")))
             "getDecodedQuery" (fn [u] (g/decode-uri-component (qd/query->string (part u "vsQueryData"))))
             "getQueryData" (fn [u] (part u "vsQueryData"))
             "getParameterValue" (fn [u k] (j/invoke (part u "vsQueryData") "get" k))
             "getParameterValues" (fn [u k] (j/invoke (part u "vsQueryData") "getValues" k))
             "hasScheme" (fn [u] (not (= "" (part u "vsScheme")))) "hasUserInfo" (fn [u] (not (= "" (part u "vsUserInfo"))))
             "hasDomain" (fn [u] (not (= "" (part u "vsDomain")))) "hasPort" (fn [u] (not (nil? (part u "vsPort"))))
             "hasPath" (fn [u] (not (= "" (part u "vsPath"))))
             "hasQuery" (fn [u] (not (= "" (qd/query->string (part u "vsQueryData")))))
             "hasFragment" (fn [u] (not (= "" (part u "vsFragment"))))
             "setScheme" (fn [u s & r] (let [s (if (first r) (decode-keeping-25 (j/to-str s)) (j/to-str s))]
                                         (set-part! u "vsScheme" (if (clojure.string/ends-with? s ":") (subs s 0 (dec (count s))) s))))
             "setUserInfo" (fn [u s & r] (set-part! u "vsUserInfo" (if (first r) (decode-or-empty s) (j/to-str s))))
             "setDomain" (fn [u s & r] (set-part! u "vsDomain" (if (first r) (decode-keeping-25 (j/to-str s)) (j/to-str s))))
             "setPort" (fn [u p] (set-part! u "vsPort" (port-of p)))
             "setPath" (fn [u s & r] (set-part! u "vsPath" (if (first r) (decode-keeping-25 (j/to-str s)) (j/to-str s))))
             "setFragment" (fn [u s & r] (set-part! u "vsFragment" (if (first r) (decode-or-empty s) (j/to-str s))))
             "setQuery" (fn [u s & r] (set-part! u "vsQueryData" (query-data-of (j/to-str s) (first r))))
             "setQueryData" (fn [u q & r] (set-part! u "vsQueryData" (query-data-of q (first r))))
             "setParameterValue" (fn [u k v] (j/invoke (part u "vsQueryData") "set" k v) u)
             "setParameterValues" (fn [u k vs] (j/invoke (part u "vsQueryData") "setValues" k vs) u)
             "removeParameter" (fn [u k] (j/invoke (part u "vsQueryData") "remove" k) u)
             "clone" (fn [u] (j/make-box "goog.Uri"
                                         [["vsScheme" (part u "vsScheme")] ["vsUserInfo" (part u "vsUserInfo")]
                                          ["vsDomain" (part u "vsDomain")] ["vsPort" (part u "vsPort")]
                                          ["vsPath" (part u "vsPath")] ["vsFragment" (part u "vsFragment")]
                                          ["vsQueryData" (j/invoke (part u "vsQueryData") "clone")]]))
             "toString" uri->string}})

(def ctor
  (j/register-global! "goog.Uri"
    (j/make-ctor "goog.Uri"
                 (fn [& a] (make (first a)))
                 nil
                 [["parse" (fn [& a] (make (first a)))]])))
