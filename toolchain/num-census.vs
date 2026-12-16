(ns num-census
  "num-census [--rows <rows.tsv>] [--counts <counts.tsv>] <file.vs> … — THE NUMBER-MODEL CENSUS (type-system unit N,
   docs/type-system/UN-one-number-system.md §2.5): read each file with vs.cst/parse, walk its tree, and write one TSV
   row per site whose answer may differ between the two number models (the marked namespace's JavaScript numbers and
   byte strings, and the one model of UN §2.1):

     <file> TAB <line> TAB <class> TAB <head> TAB <the form's first 80 bytes, whitespace runs as one space>

   Every test is syntactic, so the rows are a superset: a reader, or unit 1's types, clears the false hits. The classes:
     div      a call of /
     bits     a call of bit-* or unsigned-bit-shift-right (64-bit against 32-bit; the operand width is not known
              syntactically, so every one is listed)
     toint32  (bit-or x 0), (bit-and x -1), (bit-xor x 0): JS ToInt32 idioms, which throw on a double under Clojure
              (listed as toint32 and not again as bits)
     wide     * or + with an operand that is a literal of magnitude ≥ 2^21 or a bit-shift-left
     ovf      a try that catches ArithmeticException / Exception / Throwable / :default around + - * inc dec, and a
              thrown? / thrown-with-msg? around them: code that relies on the overflow throw
     eq       = / not= with a float-literal operand or over a / result, and a case with a float-literal test
     class    float? double? integer? int? number? rational?; and every float literal whose value is integral (1.0),
              quoted data included: its class and its printing change
     print    str / pr-str / print* / format with an operand that is a float literal or an arithmetic call
     text     count subs nth get seq of an operand not built by a collection constructor in place;
              <alias>/index-of last-index-of upper-case lower-case trim blank? starts-with? ends-with? includes?
              replace; .indexOf .lastIndexOf .substring .charAt
     byte     a one-operand (byte n) (int x) (short x) (long x) (double x) (num x)
     hint     a ^long or ^double hint
     declare  a declare of a name the file never defs
     hash     hash / mix-collection-hash / hash-combine / hash-ordered-coll / hash-unordered-coll
   What is not walked: a #_ form, a (comment …) body, the ns form. Inside a plain quote only the class rows of float
   literals are written (the data is not code; a kernel port's DSL body is typed by its literals); a syntax-quote is a
   template of code and is walked whole.

   --rows writes the rows to a file (else they go to stdout); --counts writes <file> TAB <class> TAB <n> for every
   file and class with a site, then a `*` row per class with the run's total. One file is parsed, walked and dropped
   before the next is read (rule 15: per file, never the corpus held at once).
     bin/vs run toolchain/num-census.vs src/vs/cst.vs
     bin/vs run toolchain/num-census.vs --rows r.tsv --counts c.tsv toolchain/*.vs"
  (:require [clojure.string :as str]
            [vs.cst :as cst]))

;; ── node reads ──────────────────────────────────────────────────────────────────────────────────────────────

(defn- typ [n] (cst/cst-type n))
(defn- raw [n] (let [r (cst/cst-raw n)] (if (nil? r) "" r)))

(defn- kids
  "the form children of n (no whitespace, no comments), a vector"
  [n]
  (let [c (cst/cst-child-count n)]
    (loop [i 0 acc []]
      (if (< i c)
        (let [k (cst/cst-child-at n i)]
          (recur (inc i) (if (cst/is-form-node k) (conj acc k) acc)))
        acc))))

(defn- unmeta
  "n with its ^meta wrappers taken off: the form the metadata is on"
  [n]
  (if (= (typ n) "meta")
    (let [ks (kids n)] (if (< (count ks) 2) n (unmeta (peek ks))))
    n))

(defn- call? [n] (let [t (typ n)] (or (= t "list") (= t "anon-fn"))))

(defn- head
  "the head symbol's text of a call form, or nil"
  [n]
  (when (call? n)
    (let [ks (kids n)]
      (when (pos? (count ks))
        (let [h (unmeta (nth ks 0))]
          (when (= (typ h) "symbol") (raw h)))))))

(defn- base
  "a symbol's name without its namespace or alias: clojure.core/count → count; / and clojure.core// → /"
  [s]
  (if (or (= s "/") (str/ends-with? s "//"))
    "/"
    (let [i (str/last-index-of s "/")]
      (if (nil? i) s (subs s (inc i))))))

(defn- qualifier [s]
  (let [i (str/last-index-of s "/")]
    (if (or (nil? i) (= s "/")) nil (subs s 0 i))))

(defn- core-head?
  "is the head s the clojure.core name nm, bare or spelled clojure.core/nm (never another namespace's)"
  [s nm]
  (and (some? s) (= (base s) nm) (let [q (qualifier s)] (or (nil? q) (= q "clojure.core") (= q "core") (= q "cljs.core")))))

(defn- core-in? [s names] (and (some? s) (contains? names (base s)) (core-head? s (base s))))

;; ── number literals ─────────────────────────────────────────────────────────────────────────────────────────

(defn- unsigned [s] (if (or (str/starts-with? s "-") (str/starts-with? s "+")) (subs s 1) s))

(defn- hex? [s] (let [u (unsigned s)] (or (str/starts-with? u "0x") (str/starts-with? u "0X"))))

(defn- float-lit?
  "does the number token s read as a Double: a point or an exponent, no radix, no hex, no N or M suffix"
  [s]
  (and (not (hex? s))
       (not (str/includes? s "r")) (not (str/includes? s "R"))
       (not (str/ends-with? s "N")) (not (str/ends-with? s "M"))
       (not (str/starts-with? s "##"))
       (or (str/includes? s ".") (str/includes? s "e") (str/includes? s "E"))))

(defn- float-node? [n] (and (= (typ n) "number") (float-lit? (raw n))))

(defn- integral-float?
  [s]
  (and (float-lit? s)
       (let [d (parse-double s)]
         ;; past 2^53 every double is an integer; under it, the long it truncates to is the test
         (and (some? d) (or (>= (abs d) 9.007199254740992E15) (== d (double (long d))))))))

(defn- strip-zeros [s] (let [t (str/replace s #"^0+" "")] (if (= t "") "0" t)))

(defn- wide-lit?
  "is the number token s a literal of magnitude ≥ 2^21 (2097152)"
  [s]
  (let [u (unsigned (if (str/ends-with? s "N") (subs s 0 (dec (count s))) s))]
    (cond
      (hex? s) (let [d (strip-zeros (subs u 2))]
                 (or (> (count d) 6)
                     (and (= (count d) 6) (not (contains? #{"0" "1"} (subs d 0 1))))))
      (float-lit? s) (let [d (parse-double s)] (and (some? d) (>= (abs d) 2097152.0)))
      (some? (re-find #"^[0-9]+$" u)) (let [d (strip-zeros u)]
                                        (or (> (count d) 7)
                                            (and (= (count d) 7) (>= (compare d "2097152") 0))))
      :else false)))

(defn- lit-is? [n s] (and (= (typ n) "number") (= (raw n) s)))

;; ── the name tables ─────────────────────────────────────────────────────────────────────────────────────────

(def arith #{"+" "-" "*" "inc" "dec"})
(def arith-wide #{"+" "-" "*" "/" "quot" "rem" "mod" "inc" "dec" "max" "min" "abs" "double" "float"})
(def class-preds #{"float?" "double?" "integer?" "int?" "number?" "rational?"})
(def printers #{"str" "pr-str" "print" "println" "prn" "pr" "print-str" "println-str" "prn-str" "format"})
(def text-core #{"count" "subs" "nth" "get" "seq"})
(def text-string #{"index-of" "last-index-of" "upper-case" "lower-case" "trim" "blank?" "starts-with?" "ends-with?"
                   "includes?" "replace"})
(def text-methods #{".indexOf" ".lastIndexOf" ".substring" ".charAt"})
(def casts #{"byte" "int" "short" "long" "double" "num"})
(def hashes #{"hash" "mix-collection-hash" "hash-combine" "hash-ordered-coll" "hash-unordered-coll"})
(def catch-classes #{"ArithmeticException" "java.lang.ArithmeticException" "Exception" "java.lang.Exception"
                     "Throwable" "java.lang.Throwable" ":default"})
;; a call of one of these builds a collection in place, so count / nth / get / seq of it reads no string
(def coll-makers #{"vec" "vector" "list" "hash-map" "array-map" "sorted-map" "hash-set" "set" "sorted-set" "conj"
                   "cons" "assoc" "dissoc" "into" "map" "mapv" "filter" "filterv" "remove" "keys" "vals" "range"
                   "concat" "rest" "next" "reverse" "sort" "sort-by" "seq" "take" "drop" "take-while" "drop-while"
                   "distinct" "partition" "partition-all" "interleave" "interpose" "repeat" "iterate" "zipmap"
                   "merge" "select-keys" "update" "update-in" "assoc-in" "subvec" "butlast" "pop" "mapcat" "keep"
                   "for" "re-seq" "split" "split-lines" "transient" "persistent!" "make-array" "object-array"
                   "int-array" "long-array" "double-array" "aclone" "to-array" "into-array" "line-seq"})

(defn- coll-built? [n]
  (let [n (unmeta n) t (typ n)]
    (or (= t "vector") (= t "map") (= t "set")
        (and (call? n) (let [h (head n)] (and (some? h) (contains? coll-makers (base h))))))))

(defn- holds-arith?
  "does any form at or under n call + - * inc dec"
  [n]
  (let [t (typ n)]
    (cond
      (or (= t "discard") (= t "string") (= t "quote")) false
      (and (call? n) (core-in? (head n) arith)) true
      :else (let [ks (kids n) c (count ks)]
              (loop [i 0]
                (if (< i c) (if (holds-arith? (nth ks i)) true (recur (inc i))) false))))))

(defn- def-names
  "every name a def-headed form of the tree defines, a set"
  [n acc]
  (let [t (typ n)]
    (if (or (= t "discard") (= t "string"))
      acc
      (let [ks (kids n)
            acc (if (and (call? n) (cst/is-def-head (head n)) (> (count ks) 1))
                  (let [nm (unmeta (nth ks 1))]
                    (if (= (typ nm) "symbol") (conj acc (raw nm)) acc))
                  acc)]
        (reduce (fn [a k] (def-names k a)) acc ks)))))

;; ── the walk ────────────────────────────────────────────────────────────────────────────────────────────────

(defn- snippet
  "the first 80 bytes of n's text in src, cut on a UTF-8 boundary, whitespace runs as one space"
  [src n]
  (let [s (cst/cst-start-byte n) e (cst/cst-end-byte n)]
    (if (or (nil? s) (nil? e))
      ""
      (let [cut (min e (+ s 80))
            cut (loop [c cut]
                  (if (and (> c s) (< c e) (let [b (.charCodeAt src c)] (and (>= b 128) (< b 192))))
                    (recur (dec c))
                    c))]
        (str/trim (str/replace (.slice src s cut) #"\s+" " "))))))

(defn- row [st file src n cls hd]
  (let [line (let [l (cst/cst-line n)] (if (nil? l) 0 l))]
    (swap! st (fn [m]
                (-> m
                    (update :rows conj (str file "\t" line "\t" cls "\t" hd "\t" (snippet src n)))
                    (update-in [:counts cls] (fn [c] (inc (or c 0)))))))))

(defn- call-rows
  "the rows of one call form n (head h, operands as): every class but class-of-literal, hint and declare's own walk"
  [st file src defs n h as]
  (let [b (base h) na (count as)]
    (when (= b "/") (when (core-head? h "/") (row st file src n "div" h)))
    (when (and (core-head? h b) (or (str/starts-with? b "bit-") (= b "unsigned-bit-shift-right")))
      (if (and (= na 2)
               (or (and (contains? #{"bit-or" "bit-xor"} b) (or (lit-is? (nth as 1) "0") (lit-is? (nth as 0) "0")))
                   (and (= b "bit-and") (or (lit-is? (nth as 1) "-1") (lit-is? (nth as 0) "-1")))))
        (row st file src n "toint32" h)
        (row st file src n "bits" h)))
    (when (and (or (core-head? h "*") (core-head? h "+"))
               (some (fn [a] (let [a (unmeta a)]
                               (or (and (= (typ a) "number") (wide-lit? (raw a)))
                                   (and (call? a) (core-head? (head a) "bit-shift-left")))))
                     as))
      (row st file src n "wide" h))
    (when (= h "try")
      (let [catches (filter (fn [a] (and (call? a) (= (head a) "catch"))) as)
            body (remove (fn [a] (and (call? a) (contains? #{"catch" "finally"} (head a)))) as)]
        (when (and (some (fn [c] (let [ks (kids c)] (and (> (count ks) 1) (contains? catch-classes (raw (nth ks 1)))))) catches)
                   (some holds-arith? body))
          (row st file src n "ovf" h))))
    (when (and (contains? #{"thrown?" "thrown-with-msg?"} b) (some holds-arith? as))
      (row st file src n "ovf" h))
    (when (and (or (core-head? h "=") (core-head? h "not="))
               (some (fn [a] (let [a (unmeta a)] (or (float-node? a) (and (call? a) (core-head? (head a) "/"))))) as))
      (row st file src n "eq" h))
    (when (and (= h "case") (> na 2))
      (let [pairs (quot (dec na) 2)]
        (when (some (fn [k]
                      (let [t (nth as (inc (* 2 k)))]
                        (or (float-node? t) (and (= (typ t) "list") (some float-node? (kids t))))))
                    (range pairs))
          (row st file src n "eq" h))))
    (when (core-in? h class-preds) (row st file src n "class" h))
    (when (and (core-in? h printers)
               (some (fn [a] (let [a (unmeta a)]
                               (or (float-node? a)
                                   (and (call? a) (let [ah (head a)]
                                                    (and (some? ah) (or (core-in? ah arith-wide) (str/starts-with? ah "Math/"))))))))
                     as))
      (row st file src n "print" h))
    (when (and (core-in? h text-core) (pos? na) (not (coll-built? (nth as 0)))
               (not (and (= b "get") (> na 1) (= (typ (nth as 1)) "keyword"))))
      (row st file src n "text" h))
    (when (and (contains? text-string b) (some? (qualifier h)) (not (core-head? h b)))
      (row st file src n "text" h))
    (when (contains? text-methods h) (row st file src n "text" h))
    (when (and (core-in? h casts) (= na 1)) (row st file src n "byte" h))
    (when (core-in? h hashes) (row st file src n "hash" h))
    (when (= h "declare")
      (doseq [a as]
        (let [a (unmeta a)]
          (when (and (= (typ a) "symbol") (not (contains? defs (raw a))))
            (row st file src a "declare" h)))))))

(defn- walk
  "write n's rows and its descendants'. quoted: inside a plain quote, where only float literals are read"
  [st file src defs n quoted]
  (let [t (typ n)]
    (cond
      (or (= t "discard") (= t "string") (= t "regex") (= t "comment") (= t "ws")) nil
      (= t "number") (when (integral-float? (raw n)) (row st file src n "class" (raw n)))
      (= t "quote") (doseq [k (kids n)] (walk st file src defs k true))
      (= t "meta")
      (let [ks (kids n)]
        (when (and (not quoted) (pos? (count ks)))
          (let [m (nth ks 0)]
            (when (and (= (typ m) "symbol") (contains? #{"long" "double"} (raw m)))
              (row st file src n "hint" (str "^" (raw m))))))
        (doseq [k ks] (walk st file src defs k quoted)))
      :else
      (let [ks (kids n)
            h (when (not quoted) (head n))]
        (when (not (or (= h "comment") (= h "ns")))
          (when (some? h) (call-rows st file src defs n h (subvec ks 1)))
          (doseq [k ks] (walk st file src defs k quoted)))))))

(defn census-file
  "{:rows [<tsv line> …] :counts {<class> n}} for the file at path, or nil when it cannot be read"
  [path]
  (let [src (try (slurp path) (catch Exception _ nil))]
    (when (some? src)
      (let [root (cst/parse src)
            defs (def-names root #{})
            st (atom {:rows [] :counts {}})]
        (walk st path src defs root false)
        @st))))

(def classes ["div" "bits" "toint32" "wide" "ovf" "eq" "class" "print" "text" "byte" "hint" "declare" "hash"])

(defn- parse-args [args]
  (loop [a (seq args) o {:files []}]
    (if (nil? a)
      o
      (let [x (first a)]
        (cond
          (= x "--rows") (recur (nnext a) (assoc o :rows (second a)))
          (= x "--counts") (recur (nnext a) (assoc o :counts (second a)))
          :else (recur (next a) (update o :files conj x)))))))

(defn -main [& args]
  (let [o (parse-args args)]
    (if (empty? (:files o))
      (do (binding [*out* *err*] (println "usage: num-census [--rows <rows.tsv>] [--counts <counts.tsv>] <file.vs> …")) 2)
      (let [res (loop [fs (seq (:files o)) rows [] counts [] totals {} unread []]
                  (if (nil? fs)
                    {:rows rows :counts counts :totals totals :unread unread}
                    (let [f (first fs)
                          r (census-file f)]
                      (if (nil? r)
                        (recur (next fs) rows counts totals (conj unread f))
                        (recur (next fs)
                               (into rows (:rows r))
                               (into counts (keep (fn [c] (when-let [k (get (:counts r) c)] (str f "\t" c "\t" k))) classes))
                               (merge-with + totals (:counts r))
                               unread)))))
            rows-text (apply str (map (fn [l] (str l "\n")) (:rows res)))
            counts-text (str (apply str (map (fn [l] (str l "\n")) (:counts res)))
                             (apply str (map (fn [c] (str "*\t" c "\t" (get (:totals res) c 0) "\n")) classes)))]
        (if (:rows o) (spit (:rows o) rows-text) (print rows-text))
        (when (:counts o) (spit (:counts o) counts-text))
        (binding [*out* *err*]
          (doseq [f (:unread res)] (println "num-census: cannot read" f))
          (println (str "num-census: " (count (:files o)) " files · " (count (:rows res)) " sites"
                        (apply str (map (fn [c] (str " · " c " " (get (:totals res) c 0))) classes)))))
        (if (empty? (:unread res)) 0 1)))))

(let [code (apply -main *command-line-args*)]
  (when (not= code 0) (System/exit code)))
