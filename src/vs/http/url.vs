(ns vs.http.url
  "vs.http.url — percent-decoding, query strings and absolute URLs, native .vs (L18 M6: what a Worker took from `new URL(…)`
   and `url.searchParams`). Pure functions over strings, no host call.

   (decode s)            decodeURIComponent: each %XX escape of an ASCII byte, and each well-formed UTF-8 sequence of
                         escapes, as the character it names; a malformed escape is left as written (decodeURIComponent
                         throws; a request must not)
   (query-pairs qs)      a query string (no leading ?) as a vector of [name value] pairs in order, both decoded, `+` a
                         space — URLSearchParams' reading; nil and \"\" are no pairs
   (query-get qs name)   the first value of `name`, nil when absent — searchParams.get
   (parse s)             an absolute URL as {:scheme :host :hostname :port :pathname :search :hash}, nil when `s` is no
                         URL (`new URL(s)` throws). :host is the URL's host — the host name, lower case, then
                         \":port\" unless the port is the scheme's default; :search keeps its \"?\", :hash its \"#\"
                         (each \"\" when empty); :pathname is \"/\" for an empty path of a special scheme.

   Special schemes (http https ws wss ftp file) take any run of slashes after the colon and read `\\` as `/`; another
   scheme with // has an authority, without it an empty host and the rest as its path. Userinfo is dropped from the host.
   Not read: IDNA, percent-encoding of the path, IPv6 zones, dot-segment removal."
  (:require [clojure.string :as str]))

(defn- -hex-val [c]
  (cond (and (>= c 48) (<= c 57)) (- c 48)
        (and (>= c 97) (<= c 102)) (- c 87)
        (and (>= c 65) (<= c 70)) (- c 55)
        :else -1))

(defn- -escape-at
  "the byte the escape %XX at index i names, -1 when s has no well-formed escape there"
  [s i]
  (if (and (< (+ i 2) (vs.core/byte-count s)) (= 37 (.charCodeAt s i)))
    (let [h (-hex-val (.charCodeAt s (+ i 1)))
          l (-hex-val (.charCodeAt s (+ i 2)))]
      (if (and (>= h 0) (>= l 0)) (+ (* 16 h) l) -1))
    -1))

(defn- -utf8-len
  "the length of the UTF-8 sequence a lead byte opens (0: not a lead byte)"
  [b]
  (cond (and (>= b 194) (<= b 223)) 2
        (and (>= b 224) (<= b 239)) 3
        (and (>= b 240) (<= b 244)) 4
        :else 0))

(defn- -utf8-char
  "the code point of the n-byte sequence whose escapes start at index i of s, or nil when a continuation byte is
   missing or the code point is overlong, a surrogate or past U+10FFFF"
  [s i n]
  (let [lead (-escape-at s i)
        init (cond (= n 2) (bit-and lead 31) (= n 3) (bit-and lead 15) :else (bit-and lead 7))]
    (loop [k 1 cp init]
      (if (= k n)
        (let [min-cp (cond (= n 2) 128 (= n 3) 2048 :else 65536)]
          (if (or (< cp min-cp) (> cp 1114111) (and (>= cp 55296) (<= cp 57343))) nil cp))
        (let [b (-escape-at s (+ i (* 3 k)))]
          (if (and (>= b 128) (<= b 191))
            (recur (inc k) (+ (* cp 64) (bit-and b 63)))
            nil))))))

(defn decode
  "decodeURIComponent of s (see the namespace doc)"
  [s]
  (let [s (str s)
        n (vs.core/byte-count s)]
    (if (not (str/includes? s "%"))
      s
      (loop [i 0 from 0 out []]
        (if (>= i n)
          (apply str (conj out (vs.core/byte-subs s from n)))
          (let [b (-escape-at s i)]
            (cond
              (< b 0) (recur (inc i) from out)
              (< b 128) (recur (+ i 3) (+ i 3) (conj out (vs.core/byte-subs s from i) (str (char b))))
              :else
              (let [len (-utf8-len b)
                    cp  (when (> len 0) (-utf8-char s i len))]
                (if (nil? cp)
                  (recur (+ i 3) from out)
                  (recur (+ i (* 3 len)) (+ i (* 3 len)) (conj out (vs.core/byte-subs s from i) (str (char cp)))))))))))))

(defn- -form-decode [s] (decode (str/replace s "+" " ")))

(defn query-pairs
  "a query string as [[name value] …], decoded (see the namespace doc)"
  [qs]
  (if (or (nil? qs) (= qs ""))
    []
    (reduce (fn [acc part]
              (if (= part "")
                acc
                (let [i (vs.core/byte-index-of part "=")]
                  (conj acc (if (nil? i)
                              [(-form-decode part) ""]
                              [(-form-decode (vs.core/byte-subs part 0 i)) (-form-decode (vs.core/byte-subs part (inc i)))])))))
            []
            (str/split qs #"&" -1))))

(defn query-get
  "the first value of `name` in query string qs, nil when absent"
  [qs name]
  (some (fn [[k v]] (when (= k name) v)) (query-pairs qs)))

;; ── absolute URLs ──────────────────────────────────────────────────────────────────────────────────────────────

(def ^:private -special-ports {"http" "80" "https" "443" "ws" "80" "wss" "443" "ftp" "21" "file" nil})

(defn- -first-index
  "the index of the first of the characters in `chars` (a string) at or after `from`, else the length"
  [s chars from]
  (let [n (vs.core/byte-count s)]
    (loop [i from]
      (cond (>= i n) n
            (str/includes? chars (vs.core/byte-subs s i (inc i))) i
            :else (recur (inc i))))))

(defn- -digits? [s] (and (not= s "") (boolean (re-matches #"[0-9]+" s))))

(defn- -split-host
  "[hostname port] of an authority's host part (no userinfo): port \"\" when absent; nil when the port is no number"
  [hp]
  (if (str/starts-with? hp "[")
    (let [e (vs.core/byte-index-of hp "]")]
      (when (some? e)
        (let [after (vs.core/byte-subs hp (inc e))]
          (cond (= after "") [(vs.core/byte-subs hp 0 (inc e)) ""]
                (and (str/starts-with? after ":") (or (= after ":") (-digits? (vs.core/byte-subs after 1)))) [(vs.core/byte-subs hp 0 (inc e)) (vs.core/byte-subs after 1)]
                :else nil))))
    (let [c (vs.core/byte-last-index-of hp ":")]
      (if (nil? c)
        [hp ""]
        (let [p (vs.core/byte-subs hp (inc c))]
          (when (or (= p "") (-digits? p)) [(vs.core/byte-subs hp 0 c) p]))))))

(defn parse
  "an absolute URL string as {:scheme :host :hostname :port :pathname :search :hash}; nil when it is no URL"
  [s]
  (let [m (re-matches #"([A-Za-z][A-Za-z0-9+.\-]*):([\s\S]*)" (str/trim (str s)))]
    (when m
      (let [scheme  (str/lower-case (nth m 1))
            tail0   (nth m 2)
            special (contains? -special-ports scheme)
            body    (if special (str/replace tail0 "\\" "/") tail0)
            auth?   (if special true (str/starts-with? body "//"))]
        (let [after (cond (not auth?) nil
                          special (let [n (vs.core/byte-count body)]
                                    (loop [i 0] (if (and (< i n) (= "/" (vs.core/byte-subs body i (inc i)))) (recur (inc i)) (vs.core/byte-subs body i))))
                          :else (vs.core/byte-subs body 2))
              end   (if auth? (-first-index after "/?#" 0) 0)
              auth  (if auth? (vs.core/byte-subs after 0 end) "")
              tail  (if auth? (vs.core/byte-subs after end) body)
              at    (vs.core/byte-last-index-of auth "@")
              hp    (if (nil? at) auth (vs.core/byte-subs auth (inc at)))
              hh    (-split-host hp)]
          (when (and (some? hh) (or (not special) (not= (first hh) "") (= scheme "file")))
            (let [hostname (str/lower-case (first hh))
                  port     (let [p (second hh)] (if (= p (get -special-ports scheme)) "" p))
                  port-n   (when (not= port "") (parse-long port))
                  q        (vs.core/byte-index-of tail "?")
                  h        (vs.core/byte-index-of tail "#")
                  q        (when (and (some? q) (or (nil? h) (< q h))) q)
                  p-end    (cond (some? q) q (some? h) h :else (vs.core/byte-count tail))
                  path     (vs.core/byte-subs tail 0 p-end)
                  search   (if (some? q) (vs.core/byte-subs tail q (if (some? h) h (vs.core/byte-count tail))) "")
                  hash     (if (some? h) (vs.core/byte-subs tail h) "")
                  search   (if (= search "?") "" search)
                  hash     (if (= hash "#") "" hash)]
              (when (or (nil? port-n) (<= port-n 65535))
                {:scheme   scheme
                 :hostname hostname
                 :port     port
                 :host     (if (= port "") hostname (str hostname ":" port))
                 :pathname (if (and special (= path "")) "/" path)
                 :search   search
                 :hash     hash}))))))))
