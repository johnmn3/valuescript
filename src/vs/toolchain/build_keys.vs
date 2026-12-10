(ns vs.toolchain.build-keys
  "vs.toolchain.build-keys — action keys and unit digests for the Bazel build-out
   (IMPL-PLAN §3.3; W1-B). The canonical EDN encoding is defined once, here:
   every key in the build system — engine B's, engine A's, and the Starlark
   generator's checked-in key table — is sha256 over this encoding, so a
   disagreement about the encoding is a disagreement about every key.

   Canonical EDN, exactly:
     nil         -> nil
     boolean     -> true | false
     integer     -> decimal, no leading zeros, no plus sign (a non-integer
                    number is a caller error, not an encoding choice)
     string      -> double-quoted; the escapes are \\\" \\\\ \\n \\r \\t, and
                    any other character below U+0020 as \\uXXXX (lowercase
                    hex, exactly four digits); every other character is
                    written literally
     keyword     -> :name or :ns/name, as written
     symbol      -> name or ns/name, unquoted
     sequential  -> [e e ...], space-separated
     set         -> #{e e ...}, elements sorted by their canonical encodings
     map         -> {k v k v ...}, entries sorted by the canonical encoding
                    of the key
   Sorting compares canonical-encoding strings code unit by code unit. No
   locale, no hash order, no insertion order reaches the output: the same
   logical value encodes to the same string in any process.

   A unit digest (§3.3) is the sha256 of the canonical encoding of
   {:unit :ns|:record|:lib :sister <kw> :records <sorted native digests>
    :srcs <sorted source digests>}. A native digest is a sister's own digest
   of its record: a VS record arrives already digested (its record digest,
   unchanged); class bytes (TeaVM/Java), compiled-module bytes
   (Basilisp/Python), export-data bytes (Glojure/Go) and wasm module bytes
   (Jank/C++) arrive raw and are digested by bytes-digest.

   An action key (§3.3) is the sha256 of the canonical encoding of
   {:rule <kw+version> :tool {:id :digest} :cmd <canonical argv>
    :env <sorted declared env> :inputs <sorted unit digests>
    :sister <configuration> :unit <unit> :grant <capability set + facets>}.
   The grant is in the key: the same inputs under a wider grant are a
   different action and a different cache entry."
  {:vs/lang true}
  (:require [clojure.string :as cstr]
            [vs.toolchain.sha256 :as sha256]))

(def ^:private hex-digits "0123456789abcdef")

(defn- hex4
  "n as exactly four lowercase hex digits (the \\uXXXX escape body)"
  [n]
  (let [d (fn [shift] (subs hex-digits (bit-and (unsigned-bit-shift-right n shift) 15)
                            (+ (bit-and (unsigned-bit-shift-right n shift) 15) 1)))]
    (str (d 12) (d 8) (d 4) (d 0))))

(defn- escape-char
  "the canonical escape of char code n, or nil when n stands for itself"
  [n]
  (cond (= n 34) "\\\""
        (= n 92) "\\\\"
        (= n 10) "\\n"
        (= n 13) "\\r"
        (= n 9) "\\t"
        (< n 32) (str "\\u" (hex4 n))
        :else nil))

(defn- plain?
  "true when s has no character to escape (the common case: digests, labels, paths)"
  [s]
  (let [n (.-length s)]
    (loop [i 0] (if (= i n) true (let [c (.charCodeAt s i)] (if (or (< c 32) (= c 34) (= c 92)) false (recur (inc i))))))))

(defn- escape-string
  "s with the canonical escapes applied (no surrounding quotes). One scan by char code: a string with nothing to
   escape (every digest, label and path) is s itself; otherwise its runs and escapes joined once (W2-C overhead fix:
   the per-char seq + str rebuild was O(n^2) and the hot spot of every key and manifest; bytes unchanged)"
  [s]
  (let [n (.-length s)]
    (if (plain? s)
      s
      (loop [i 0 st 0 parts nil]
        (if (= i n)
          (if (nil? parts) s (cstr/join (conj parts (.slice s st n))))
          (if-let [e (escape-char (.charCodeAt s i))]
            (recur (inc i) (inc i) (conj (or parts []) (.slice s st i) e))
            (recur (inc i) st parts)))))))

(defn- join
  "the strings of xs, space-separated (joined once: W2-C overhead fix, bytes unchanged)"
  [xs]
  ;; clojure.string/join: measured 60x faster than (apply str (interpose ...)), which dominated every encoding
  (cstr/join " " xs))

(defn canonical-edn
  "the canonical EDN encoding of x, as defined in this namespace's docstring.
   Throws ex-info {:type :build-keys/non-integer-number} on a non-integer
   number and {:type :build-keys/unencodable} on a value with no canonical
   form (a function, an atom, a character, ...) — an unencodable key input
   is a caller bug, never a silent encoding."
  [x]
  (cond (nil? x) "nil"
        (true? x) "true"
        (false? x) "false"
        (string? x) (str "\"" (escape-string x) "\"")
        (keyword? x) (str ":" (when-let [ns (namespace x)] (str ns "/")) (name x))
        (symbol? x) (str (when-let [ns (namespace x)] (str ns "/")) (name x))
        (integer? x) (str (long x))
        ;; an integral double (a JavaScript number under the language model, where integer? held) keeps its
        ;; decimal encoding: 2.0 encodes as 2, as it always has
        (and (float? x) (< -9.007199254740992E15 x 9.007199254740992E15) (== x (double (long x)))) (str (long x))
        (number? x) (throw (ex-info (str "build-keys: non-integer number has no canonical encoding: " x)
                                    {:type :build-keys/non-integer-number :value x}))
        (map? x) (str "{"
                      (join (map (fn [[ke v]] (str ke " " (canonical-edn v)))
                                 ;; each key encoded once, then sorted by its encoding (W2-C overhead fix: the
                                 ;; key-fn re-encoded a key per comparison; same order, same bytes)
                                 (sort-by first (map (fn [e] [(canonical-edn (key e)) (val e)]) x))))
                      "}")
        (set? x) (str "#{" (join (sort-by identity (map canonical-edn x))) "}")
        (sequential? x) (str "[" (join (map canonical-edn x)) "]")
        :else (throw (ex-info (str "build-keys: no canonical encoding for " (pr-str x))
                              {:type :build-keys/unencodable :value x}))))

(defn canonical-digest
  "the sha256 (lowercase hex) of the canonical encoding of x"
  [x]
  (sha256/hex (canonical-edn x)))

(defn bytes-digest
  "the native digest of raw record bytes (a binary or a byte string):
   sha256, lowercase hex. VS records do not pass through here — their
   existing record digest is their native digest, unchanged (§3.3)."
  [bytes]
  (sha256/hex bytes))

(defn unit-digest
  "the digest of one unit: {:unit :ns|:record|:lib :sister <kw>
   :records <native digests> :srcs <source digests>}. The member digests
   are sorted here, so the digest depends on the member set, never on the
   order the caller collected it in; it changes iff a member digest, the
   unit kind, or the sister changes."
  [{:keys [unit sister records srcs]}]
  (canonical-digest {:unit unit
                     :sister sister
                     :records (vec (sort records))
                     :srcs (vec (sort srcs))}))

(defn action-key
  "the key of one action: {:rule <kw+version> :tool {:id :digest}
   :cmd <argv vector> :env <declared env, a map or [k v] pairs>
   :inputs <unit digests> :sister <configuration> :unit <unit>
   :grant <capability set + facet detail>}. The input digests are sorted
   here and the declared env is taken as a map, so the key depends on the
   action's logical content only — never on collection order."
  [{:keys [rule tool cmd env inputs sister unit grant]}]
  (canonical-digest {:rule rule
                     :tool {:id (:id tool) :digest (:digest tool)}
                     :cmd (vec cmd)
                     :env (into {} env)
                     :inputs (vec (sort inputs))
                     :sister sister
                     :unit unit
                     :grant grant}))
