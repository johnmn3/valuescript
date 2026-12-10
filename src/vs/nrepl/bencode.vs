(ns vs.nrepl.bencode
  "vs.nrepl.bencode — bencode, the nREPL wire format, over VS byte strings. No host objects: a message is a VS map
   (string keys), a list a vector, a byte string a string, an integer a number.

     i<int>e           an integer            i42e  i-3e
     <len>:<bytes>     a byte string         5:hello  (len counts BYTES: a VS string is its UTF-8 bytes)
     l<items>e         a list                l1:a1:be
     d<key value…>e    a dictionary          d2:id1:72:op4:evale  (keys are byte strings, written sorted)

   `encode` writes one value. `decode` is stream-friendly: it takes the bytes received so far and answers
   [values rest] — every COMPLETE value at the front, in order, and the incomplete tail to keep for the next read
   (a frame split anywhere, even inside a length prefix, waits for its remaining bytes). Malformed input throws
   ex-info {:vs.nrepl/bencode …}.

   Encoding maps nREPL's absence of nil and booleans: a nil dictionary value is left out, nil elsewhere is the
   empty string, true / false are the strings \"true\" / \"false\"; a keyword is its name's string (\":k\"), a
   non-integer number its decimal string." {:vs/lang true})

;; ── encoding ────────────────────────────────────────────────────────────────────────────────────────────────

(declare encode-into)

(defn- enc-str [s] (str (.-length s) ":" s))   ; the length counts BYTES

(defn- key-str [k] (if (keyword? k) (subs (str k) 1) (str k)))

(defn- enc-map [m]
  (let [ks (sort (map key-str (filter (fn [k] (some? (get m k))) (keys m))))
        by (into {} (map (fn [k] [(key-str k) (get m k)]) (keys m)))]
    (str "d" (apply str (map (fn [k] (str (enc-str k) (encode-into (get by k)))) ks)) "e")))

(defn encode-into
  "one value -> its bencode bytes"
  [v]
  (cond
    (nil? v) "0:"
    (keyword? v) (enc-str (str v))
    (string? v) (enc-str v)
    (integer? v) (str "i" v "e")
    ;; a whole double is an integer on the wire ("i2e", as the language namespace's integer? read it); a ratio its double
    (and (double? v) (< -1.0e18 v 1.0e18) (== v (double (long v)))) (str "i" (long v) "e")
    (number? v) (enc-str (str (if (ratio? v) (double v) v)))
    (map? v) (enc-map v)
    (or (vector? v) (seq? v) (set? v)) (str "l" (apply str (map encode-into v)) "e")
    (true? v) (enc-str "true")
    (false? v) (enc-str "false")
    (symbol? v) (enc-str (str v))
    :else (throw (ex-info (str "bencode: cannot encode " (pr-str v)) {:vs.nrepl/bencode :encode}))))

(defn encode
  "a value (a map, vector, string, integer) -> its bencode byte string"
  [v]
  (encode-into v))

;; ── decoding ────────────────────────────────────────────────────────────────────────────────────────────────

(def -incomplete "\u0000vs.nrepl/incomplete")
(defn- incomplete? [x] (= x -incomplete))

(defn- bad [msg i] (throw (ex-info (str "bencode: " msg " at byte " i) {:vs.nrepl/bencode :malformed :at i})))

(defn- b-at [s i] (.charCodeAt s i))
(defn- digit? [b] (and (>= b 48) (<= b 57)))

(declare read-value)

(defn- read-int
  "i<digits>e at i -> [n next] or incomplete"
  [s i]
  (let [n (.-length s)]
    (loop [j (inc i) neg false acc 0 digits 0]
      (if (>= j n)
        -incomplete
        (let [b (b-at s j)]
          (cond
            (and (= b 45) (= j (inc i))) (recur (inc j) true acc digits)
            (digit? b) (recur (inc j) neg (+ (* acc 10) (- b 48)) (inc digits))
            (and (= b 101) (> digits 0)) [(if neg (- acc) acc) (inc j)]
            :else (bad "bad integer" j)))))))

(defn- read-bytes
  "<len>:<bytes> at i -> [string next] or incomplete"
  [s i]
  (let [n (.-length s)]
    (loop [j i len 0]
      (if (>= j n)
        -incomplete
        (let [b (b-at s j)]
          (cond
            (digit? b) (recur (inc j) (+ (* len 10) (- b 48)))
            (= b 58) (let [start (inc j) end (+ start len)]
                       (if (> end n) -incomplete [(.slice s start end) end]))
            :else (bad "bad string length" j)))))))

(defn- read-list [s i]
  (let [n (.-length s)]
    (loop [j (inc i) out []]
      (cond
        (>= j n) -incomplete
        (= 101 (b-at s j)) [out (inc j)]
        :else (let [r (read-value s j)]
                (if (incomplete? r) -incomplete (recur (nth r 1) (conj out (nth r 0)))))))))

(defn- read-dict [s i]
  (let [n (.-length s)]
    (loop [j (inc i) out {}]
      (cond
        (>= j n) -incomplete
        (= 101 (b-at s j)) [out (inc j)]
        (not (digit? (b-at s j))) (bad "dictionary key is not a byte string" j)
        :else (let [kr (read-bytes s j)]
                (if (incomplete? kr)
                  -incomplete
                  (let [vr (read-value s (nth kr 1))]
                    (if (incomplete? vr) -incomplete (recur (nth vr 1) (assoc out (nth kr 0) (nth vr 0)))))))))))

(defn read-value
  "the value at i -> [value next], or the incomplete marker"
  [s i]
  (if (>= i (.-length s))
    -incomplete
    (let [b (b-at s i)]
      (cond
        (= b 105) (read-int s i)
        (= b 108) (read-list s i)
        (= b 100) (read-dict s i)
        (digit? b) (read-bytes s i)
        :else (bad (str "unexpected byte " b) i)))))

(defn decode
  "the bytes received so far -> [values rest]: every complete value at the front, then the incomplete tail"
  [s]
  (let [n (.-length s)]
    (loop [i 0 out []]
      (if (>= i n)
        [out ""]
        (let [r (read-value s i)]
          (if (incomplete? r)
            [out (.slice s i)]
            (recur (nth r 1) (conj out (nth r 0)))))))))

(defn decode-one
  "exactly one value from a complete byte string; throws when it is incomplete or has trailing bytes"
  [s]
  (let [[vs rest] (decode s)]
    (if (and (= 1 (count vs)) (= "" rest))
      (nth vs 0)
      (throw (ex-info "bencode: not exactly one complete value" {:vs.nrepl/bencode :count :values vs :rest rest})))))
