(ns vs.cljs.json
  "vs.cljs.json — JSON text <-> values, in .vs: the codec the bridge (vs.dom) speaks and JSON.parse / JSON.stringify
   (js.JSON) wrap.

   Strings are the runtime's UTF-8 byte strings: a non-ASCII character passes through both ways as its bytes (valid
   JSON text), a \\uXXXX escape (a surrogate pair too) reads as the character's UTF-8 bytes, and the writer escapes
   only the quote, the backslash and the control characters below 0x20. A number reads as a double, as JavaScript
   reads every JSON number.

   (read-str s)                 the value of the JSON text s, objects as string-keyed maps
   (read-str s obj-fn arr-fn)   objects passed to obj-fn as a vector of [key value] pairs in text order, arrays to
                                arr-fn as a vector — what JSON.parse uses to build JavaScript objects and arrays
   (write-str x)                the JSON text of x: maps (keyword keys written by name), vectors and seqs, strings,
                                keywords (by name), numbers (NaN and the infinities as null), booleans, nil")

(defn- ws [s p]
  (loop [p p]
    (let [c (.charCodeAt s p)]
      (if (or (= c 32) (= c 10) (= c 13) (= c 9)) (recur (inc p)) p))))

(defn- fail [s p what]
  (throw (ex-info (str "JSON: " what " at position " p) {:vs-type "js.SyntaxError" :position p})))

(defn- hex-digit [c]
  (cond (and (>= c 48) (<= c 57)) (- c 48)
        (and (>= c 97) (<= c 102)) (- c 87)
        (and (>= c 65) (<= c 70)) (- c 55)
        :else -1))

(defn- hex4 [s p]
  (let [a (hex-digit (.charCodeAt s p)) b (hex-digit (.charCodeAt s (+ p 1)))
        c (hex-digit (.charCodeAt s (+ p 2))) d (hex-digit (.charCodeAt s (+ p 3)))]
    (if (or (< a 0) (< b 0) (< c 0) (< d 0)) -1 (+ (* 4096 a) (* 256 b) (* 16 c) d))))

(defn- read-string-escaped
  "a string token holding an escape, from its opening quote at p: [value end], read a character at a time — the runs
   between escapes cut whole with subs (read-string-at cuts a token with none)"
  [s p]
  (let [n (vs.core/byte-count s)]
    (loop [q (inc p)
           from (inc p)
           parts []]
      (if (>= q n)
        (fail s p "unterminated string")
        (let [c (.charCodeAt s q)]
          (cond
            (= c 34) [(apply str (conj parts (vs.core/byte-subs s from q))) (inc q)]
            (= c 92)
            (let [d (.charCodeAt s (inc q))
                  parts (conj parts (vs.core/byte-subs s from q))]
              (if (= d 117)
                (let [u (hex4 s (+ q 2))]
                  (cond
                    (< u 0) (fail s q "bad \\u escape")
                    (and (>= u 55296) (<= u 56319)
                         (= (.charCodeAt s (+ q 6)) 92)
                         (= (.charCodeAt s (+ q 7)) 117))
                    (let [lo (hex4 s (+ q 8))]
                      (if (and (>= lo 56320) (<= lo 57343))
                        (recur (+ q 12) (+ q 12)
                               (conj parts
                                     (char (+ 65536 (* 1024 (- u 55296))
                                              (- lo 56320)))))
                        (recur (+ q 6) (+ q 6) (conj parts (char 65533)))))
                    (and (>= u 55296) (<= u 57343))
                    (recur (+ q 6) (+ q 6) (conj parts (char 65533))) :else
                    (recur (+ q 6) (+ q 6) (conj parts (char u)))))
                (let [e (cond
                          (= d 110) (char 10)
                          (= d 116) (char 9)
                          (= d 114) (char 13)
                          (= d 98) (char 8)
                          (= d 102) (char 12)
                          (= d 34) "\""
                          (= d 92) "\\"
                          (= d 47) "/"
                          :else nil)]
                  (if (nil? e)
                    (fail s q "bad escape")
                    (recur (+ q 2) (+ q 2) (conj parts e))))))
            :else (recur (inc q) from parts)))))))

(defn- read-string-at
  "a string token from its opening quote at p: [value end]. A token with no escape — the base64 body a host frame
   carries, most keys — is the text up to the next quote, found and cut by the runtime string search
   (vs.core/byte-index-of, byte-subs: positions in bytes, as .charCodeAt reads them in every namespace); a token
   holding an escape is read-string-escaped's. MEASURED 2026-10-26, wasmtime, a 266,668-byte token: 172 ms a character
   at a time, 12.7 ms cut (U1-BLOB-STORE.md S6)"
  [s p]
  (let [e (vs.core/byte-index-of s "\"" (inc p))]
    (if (nil? e)
      (fail s p "unterminated string")
      (let [v (vs.core/byte-subs s (inc p) e)]
        (if (nil? (vs.core/byte-index-of v "\\"))
          [v (inc e)]
          (read-string-escaped s p))))))

(defn- number-end [s p]
  (loop [q p]
    (let [c (.charCodeAt s q)]
      (if (or (and (>= c 48) (<= c 57)) (= c 45) (= c 43) (= c 46) (= c 101) (= c 69)) (recur (inc q)) q))))

(defn- literal-at [s p word value]
  (if (= (vs.core/byte-subs s p (min (vs.core/byte-count s) (+ p (vs.core/byte-count word)))) word)
    [value (+ p (vs.core/byte-count word))]
    (fail s p "unexpected token")))

(declare read-value)

(defn- read-array [s p obj-fn arr-fn]
  (let [p (ws s (inc p))]
    (if (= (.charCodeAt s p) 93)
      [(arr-fn []) (inc p)]
      (loop [p p out []]
        (let [r (read-value s p obj-fn arr-fn)
              out (conj out (nth r 0))
              q (ws s (nth r 1))
              c (.charCodeAt s q)]
          (cond (= c 44) (recur (ws s (inc q)) out)
                (= c 93) [(arr-fn out) (inc q)]
                :else (fail s q "expected , or ]")))))))

(defn- read-object [s p obj-fn arr-fn]
  (let [p (ws s (inc p))]
    (if (= (.charCodeAt s p) 125)
      [(obj-fn []) (inc p)]
      (loop [p p out []]
        (if (not (= (.charCodeAt s p) 34))
          (fail s p "expected a string key")
          (let [kr (read-string-at s p)
                q (ws s (nth kr 1))]
            (if (not (= (.charCodeAt s q) 58))
              (fail s q "expected :")
              (let [r (read-value s (ws s (inc q)) obj-fn arr-fn)
                    out (conj out [(nth kr 0) (nth r 0)])
                    q (ws s (nth r 1))
                    c (.charCodeAt s q)]
                (cond (= c 44) (recur (ws s (inc q)) out)
                      (= c 125) [(obj-fn out) (inc q)]
                      :else (fail s q "expected , or }"))))))))))

(defn- read-value [s p obj-fn arr-fn]
  (let [p (ws s p)
        c (.charCodeAt s p)]
    (cond
      (= c 34) (read-string-at s p)
      (= c 123) (read-object s p obj-fn arr-fn)
      (= c 91) (read-array s p obj-fn arr-fn)
      (= c 116) (literal-at s p "true" true)
      (= c 102) (literal-at s p "false" false)
      (= c 110) (literal-at s p "null" nil)
      (or (= c 45) (and (>= c 48) (<= c 57)))
      (let [e (number-end s p)
            v (parse-double (vs.core/byte-subs s p e))]
        (if (nil? v) (fail s p "bad number") [v e]))
      :else (fail s p "unexpected token"))))

(defn- pairs->map [pairs]
  (loop [ps pairs m {}]
    (if (empty? ps) m (let [kv (first ps)] (recur (rest ps) (assoc m (nth kv 0) (nth kv 1)))))))

(defn read-str
  "the value of the JSON text `s`: objects as maps with string keys (or obj-fn of their [key value] pairs), arrays as
   vectors (or arr-fn of the vector). Malformed text throws an error whose :vs-type is js.SyntaxError."
  ([s] (read-str s pairs->map (fn [v] v)))
  ([s obj-fn arr-fn]
   (if (not (string? s))
     (fail "" 0 "not a string")
     (let [r (read-value s 0 obj-fn arr-fn)
           e (ws s (nth r 1))]
       (if (< e (vs.core/byte-count s)) (fail s e "unexpected text after the value") (nth r 0))))))

;; ── the writer ───────────────────────────────────────────────────────────────────────────────────────────────────
(defn- u-escape [c]
  (let [h "0123456789abcdef"]
    (str "\\u00" (subs h (quot c 16) (+ 1 (quot c 16))) (subs h (rem c 16) (+ 1 (rem c 16))))))

(defn quote-str
  "the JSON string literal of `s`: the quote, the backslash and the control characters escaped; other bytes as they are"
  [s]
  (let [n (vs.core/byte-count s)
        plain? (loop [i 0]
                 (if (= i n)
                   true
                   (let [c (.charCodeAt s i)] (if (or (< c 32) (= c 34) (= c 92)) false (recur (inc i))))))]
    (if plain?
      (str "\"" s "\"")
      (loop [i 0 from 0 out ["\""]]
        (if (= i n)
          (apply str (conj out (vs.core/byte-subs s from n) "\""))
          (let [c (.charCodeAt s i)
                e (cond (= c 34) "\\\"" (= c 92) "\\\\" (= c 10) "\\n" (= c 13) "\\r" (= c 9) "\\t"
                        (= c 8) "\\b" (= c 12) "\\f" (< c 32) (u-escape c) :else nil)]
            (if (nil? e)
              (recur (inc i) from out)
              (recur (inc i) (inc i) (conj out (vs.core/byte-subs s from i) e)))))))))

(defn nan?
  "is `x` NaN — the one number neither below nor at-or-above 0 (MEASURED: `(= x x)` is true for NaN on this runtime)"
  [x]
  (and (number? x) (not (< x 0)) (not (>= x 0))))

(def ^:private pos-inf (/ 1 0.0))
(def ^:private neg-inf (/ -1 0.0))

(defn js-number-str
  "JavaScript's Number::toString for radix 10 (ECMA-262 Number::toString), the text JSON.stringify and String(x) write:
   NaN, Infinity, -Infinity; 0 for either zero; an integer as itself; a double by the core's shortest digits, placed as
   JavaScript places them — fixed for an exponent n (x = 0.d1…dk × 10^n) in -6 < n <= 21, else d1.d2…dk e±(n-1).
   (str 5.0) is \"5.0\" (Clojure's); this is \"5\". vs.cljs/num->str is this fn."
  [x]
  (cond (nan? x) "NaN"
        (= x pos-inf) "Infinity"
        (= x neg-inf) "-Infinity"
        (zero? x) "0"
        (neg? x) (str "-" (js-number-str (- 0 x)))
        (integer? x) (str x)
        :else
        ;; the digits are ASCII, so count and subs read them alike in either unit
        (let [s (str (double x))
              e-at (or (clojure.string/index-of s "E") (clojure.string/index-of s "e"))
              mant (if e-at (subs s 0 e-at) s)
              ex (if e-at (parse-long (subs s (inc e-at))) 0)
              dot (clojure.string/index-of mant ".")
              ip (if dot (subs mant 0 dot) mant)
              all (str ip (if dot (subs mant (inc dot)) ""))
              lead (loop [i 0] (if (and (< i (count all)) (= (subs all i (inc i)) "0")) (recur (inc i)) i))
              ds (subs all lead)
              ds (loop [d ds] (if (and (> (count d) 1) (= (subs d (dec (count d))) "0")) (recur (subs d 0 (dec (count d)))) d))
              n (- (+ (count ip) ex) lead)
              k (count ds)
              zeros (fn [m] (apply str (repeat m "0")))]
          (cond (and (<= k n) (<= n 21)) (str ds (zeros (- n k)))
                (and (< 0 n) (<= n 21)) (str (subs ds 0 n) "." (subs ds n))
                (and (< -6 n) (<= n 0)) (str "0." (zeros (- 0 n)) ds)
                :else (let [e (dec n) es (str (if (neg? e) "-" "+") (if (neg? e) (- 0 e) e))]
                        (if (= k 1) (str ds "e" es) (str (subs ds 0 1) "." (subs ds 1) "e" es)))))))

(defn number-str
  "a number as JSON.stringify writes it: NaN and the infinities as null, every other number as Number::toString writes
   it (js-number-str: 5.0 as 5, 1e21 as 1e+21)"
  [x]
  (if (or (nan? x) (= x pos-inf) (= x neg-inf)) "null" (js-number-str x)))

(declare write-to)

(defn- write-seq [xs out]
  (loop [xs (seq xs) out (conj out "[") first? true]
    (if (nil? xs)
      (conj out "]")
      (recur (next xs) (write-to (first xs) (if first? out (conj out ","))) false))))

(defn- write-map [m out]
  (loop [es (seq m) out (conj out "{") first? true]
    (if (nil? es)
      (conj out "}")
      (let [e (first es)
            k (key e)
            ks (cond (keyword? k) (name k) (string? k) k :else (str k))]
        (recur (next es) (write-to (val e) (conj (if first? out (conj out ",")) (quote-str ks) ":")) false)))))

(defn- write-to [x out]
  (cond
    (nil? x) (conj out "null")
    (boolean? x) (conj out (if x "true" "false"))
    (number? x) (conj out (number-str x))
    (keyword? x) (conj out (quote-str (name x)))
    (string? x) (conj out (quote-str x))
    (map? x) (write-map x out)
    (or (vector? x) (seq? x) (list? x) (set? x)) (write-seq x out)
    (symbol? x) (conj out (quote-str (str x)))
    :else (conj out (quote-str (str x)))))

(defn write-str
  "the JSON text of `x` (maps, vectors, seqs, sets, strings, keywords by name, numbers, booleans, nil)"
  [x]
  (apply str (write-to x [])))
