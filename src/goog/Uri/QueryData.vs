(ns goog.Uri.QueryData
  "goog.Uri.QueryData — Closure's query-string class (CLJSJ, docs/cljs-compat/design.md §2.2: reitit.frontend reads a
   path's query through it — (.getQueryData uri), (.getKeys q), (.getValues q k) — and writes one with
   (goog.Uri.QueryData/createFromMap m)). An instance is a box of class goog.Uri.QueryData holding its parameters as
   {:keys [k …] :vals {k [v …]}} — the keys in first-insertion order, each key's values in order, as Closure's Map
   keeps them — and the encoded text it was made from until a change. Closure's rules: the text splits on & and each
   pair at its first =; a key and a value are decoded with urlDecode (+ is a space); encoding is urlEncode(key), then
   =urlEncode(value) unless the value is \"\", joined by &." {:vs/lang true}
  (:require [vs.cljs :as j]
            [js.globals :as g]))

(defn url-decode
  "goog.string.urlDecode: + is a space, then decodeURIComponent"
  [s]
  (g/decode-uri-component (clojure.string/replace (j/to-str s) "+" " ")))

(defn url-encode
  "goog.string.urlEncode: encodeURIComponent of the value's text"
  [s]
  (g/encode-uri-component (j/to-str s)))

(def empty-state {:keys [] :vals {}})

(defn add-value
  "the state with value `v` added under key `k`"
  [st k v]
  (let [vs (get (:vals st) k)]
    {:keys (if (nil? vs) (conj (:keys st) k) (:keys st))
     :vals (assoc (:vals st) k (conj (if (nil? vs) [] vs) v))}))

(defn set-values
  "the state with key `k`'s values replaced by `vs` (a seq); no values removes the key"
  [st k vs]
  (let [vs (vec vs)
        had? (contains? (:vals st) k)]
    (cond (empty? vs) {:keys (vec (remove (fn [x] (= x k)) (:keys st))) :vals (dissoc (:vals st) k)}
          had? (assoc st :vals (assoc (:vals st) k vs))
          :else {:keys (conj (:keys st) k) :vals (assoc (:vals st) k vs)})))

(defn parse-state
  "the parameters of encoded query text `s` (goog.uri.utils.parseQueryData)"
  [s]
  (if (or (nil? s) (= "" s))
    empty-state
    (reduce (fn [st pair]
              (let [i (clojure.string/index-of pair "=")
                    k (if (nil? i) pair (subs pair 0 i))
                    v (if (nil? i) "" (subs pair (inc i)))]
                (add-value st (url-decode k) (if (= "" v) "" (url-decode v)))))
            empty-state
            (clojure.string/split s #"&"))))

(defn- each-pair
  "f over every [k v] of a state, in order, into a vector"
  [st f]
  (reduce (fn [acc k] (reduce (fn [a v] (conj a (f k v))) acc (get (:vals st) k))) [] (:keys st)))

(defn encode-state
  "the encoded text of a state (QueryData's toString)"
  [st]
  (clojure.string/join "&" (each-pair st (fn [k v] (let [ek (url-encode k)]
                                                     (if (= "" v) ek (str ek "=" (url-encode v))))))))

(defn make
  "a QueryData made from encoded query text `s` (nil: none)"
  [s]
  (j/make-box "goog.Uri.QueryData" [["vsState" (parse-state (if (nil? s) "" (j/to-str s)))]
                                     ["vsEncoded" (if (nil? s) "" (j/to-str s))]]))

(defn query-data? [x] (and (map? x) (= "goog.Uri.QueryData" (get x :vs-type))))

(defn state-of [q] (j/get-prop q "vsState"))

(defn- change! [q st]
  (j/set-prop! q "vsState" st)
  (j/set-prop! q "vsEncoded" nil)
  q)

(defn query->string [q]
  (let [e (j/get-prop q "vsEncoded")]
    (if (nil? e)
      (let [t (encode-state (state-of q))] (j/set-prop! q "vsEncoded" t) t)
      e)))

(defn- values-of [v]
  (cond (nil? v) []
        (string? v) [v]
        (or (vector? v) (seq? v) (j/js-array? v)) (vec v)
        :else [v]))

(defn createFromMap
  "a QueryData of a map — an Object (clj->js of a map) or a map — of names to values, an array value one entry per
   element (goog.Uri.QueryData.createFromMap)"
  [m]
  (let [ks (if (j/box? m) (j/own-keys m) (keys m))
        get-v (fn [k] (if (j/box? m) (j/get-prop m k) (get m k)))]
    (j/make-box "goog.Uri.QueryData"
                [["vsState" (reduce (fn [st k]
                                      (let [v (get-v k)
                                            kk (j/-key-name k)]
                                        (if (or (vector? v) (j/js-array? v))
                                          (set-values st kk (values-of v))
                                          (add-value st kk v))))
                                    empty-state ks)]
                 ["vsEncoded" nil]])))

(defn createFromKeysValues
  "a QueryData of parallel arrays of names and values"
  [ks vs]
  (let [ks (vec ks) vs (vec vs)]
    (when (not= (count ks) (count vs)) (throw (j/js-error "js.Error" "Mismatched lengths for keys/values")))
    (j/make-box "goog.Uri.QueryData"
                [["vsState" (loop [i 0 st empty-state]
                              (if (< i (count ks)) (recur (inc i) (add-value st (nth ks i) (nth vs i))) st))]
                 ["vsEncoded" nil]])))

(j/register-class! "goog.Uri.QueryData"
  {:super "js.Object"
   :methods {"getKeys" (fn [q] (j/array-of (each-pair (state-of q) (fn [k v] k))))
             "getValues" (fn [q & r] (let [st (state-of q)]
                                       (if (empty? r)
                                         (j/array-of (each-pair st (fn [k v] v)))
                                         (j/array-of (or (get (:vals st) (j/to-str (first r))) [])))))
             "get" (fn [q k & r] (let [vs (get (:vals (state-of q)) (j/to-str k))]
                                   (if (empty? vs) (first r) (first vs))))
             "containsKey" (fn [q k] (contains? (:vals (state-of q)) (j/to-str k)))
             "containsValue" (fn [q v] (not (empty? (filter (fn [x] (= x v)) (each-pair (state-of q) (fn [k x] x))))))
             "getCount" (fn [q] (count (each-pair (state-of q) (fn [k v] v))))
             "isEmpty" (fn [q] (empty? (:keys (state-of q))))
             "add" (fn [q k v] (change! q (add-value (state-of q) (j/to-str k) v)))
             "set" (fn [q k v] (change! q (set-values (state-of q) (j/to-str k) [v])))
             "setValues" (fn [q k vs] (change! q (set-values (state-of q) (j/to-str k) (values-of vs))))
             "remove" (fn [q k] (let [had? (contains? (:vals (state-of q)) (j/to-str k))]
                                  (when had? (change! q (set-values (state-of q) (j/to-str k) [])))
                                  had?))
             "clear" (fn [q] (change! q empty-state) nil)
             "clone" (fn [q] (j/make-box "goog.Uri.QueryData" [["vsState" (state-of q)]
                                                                ["vsEncoded" (j/get-prop q "vsEncoded")]]))
             "toString" query->string
             "toDecodedString" (fn [q] (g/decode-uri-component (query->string q)))}})

(def ctor
  (j/register-global! "goog.Uri.QueryData"
    (j/make-ctor "goog.Uri.QueryData"
                 (fn [& a] (make (first a)))
                 nil
                 [["createFromMap" (fn [m & _] (createFromMap m))]
                  ["createFromKeysValues" (fn [ks vs & _] (createFromKeysValues ks vs))]])))
