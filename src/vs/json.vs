(ns vs.json
  "vs.json — JSON text <-> Clojure values, the shape the broker's auth, admin and provisioning code names
   (`json/parse`, `json/stringify` — atom.broker atom-broker/services/atom-broker/src/broker/auth/*.vs,
   handlers/admin.vs, provision/bucket.vs), over vs.cljs.json's reader and writer (.vs, no host call).

     (parse s)                 the value of the JSON text s: objects as maps with KEYWORD keys, arrays as vectors, a
                               number with no fraction inside ±2^53 as a long (the rest doubles), strings, booleans,
                               nil. Malformed text throws (vs.cljs.json's js.SyntaxError).
     (parse s {:keywordize? false})   objects keep their string keys
     (parse-or-nil s)          parse, or nil when s is nil, empty or not JSON
     (stringify x)             the JSON text of x: maps (keyword keys by name), vectors, seqs, sets, strings,
                               keywords (by name), numbers (NaN and the infinities as null), booleans, nil
     read-str / write-str      the same two under clojure.data.json's names (read-str keywordizes as parse does)

   Why the long: vs.cljs.json reads every number as a double, as JavaScript does; a JWT's `exp`, a count or an id read
   back must compare and print as the integer it was (`(str 1.7e9)` is not \"1700000000\")."
  {:vs/lang true}
  (:require [vs.cljs.json :as j]))

(def ^:private SAFE 9007199254740992)

(defn- -num [x]
  (if (and (number? x) (not (j/nan? x)) (< x SAFE) (> x (- SAFE)) (== x (long x)))
    (long x)
    x))

(defn- -obj-kw [pairs]
  (loop [ps pairs m {}]
    (if (empty? ps) m (let [kv (first ps)] (recur (rest ps) (assoc m (keyword (nth kv 0)) (-num (nth kv 1))))))))
(defn- -obj-str [pairs]
  (loop [ps pairs m {}]
    (if (empty? ps) m (let [kv (first ps)] (recur (rest ps) (assoc m (nth kv 0) (-num (nth kv 1))))))))
(defn- -arr [v] (mapv -num v))

(defn parse
  "the value of the JSON text s (objects keyword-keyed unless opts has :keywordize? false)"
  ([s] (parse s nil))
  ([s opts]
   (-num (j/read-str s (if (false? (get opts :keywordize?)) -obj-str -obj-kw) -arr))))

(defn parse-or-nil "parse, or nil when s is nil, empty or not JSON" [s]
  (when (and (string? s) (pos? (count s)))
    (try (parse s) (catch :default _ nil))))

(defn stringify "the JSON text of x" [x] (j/write-str (-num x)))

(defn read-str "parse, clojure.data.json's name" [s] (parse s))
(defn write-str "stringify, clojure.data.json's name" [x] (stringify x))
