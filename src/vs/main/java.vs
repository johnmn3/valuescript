;; java.vs — THE JAVA PRELUDE's reading of a source (ns vs.main.java), BUILD-CUTOVER §5a group 2.
;;
;; scripts/vs-wasm-leg's java_scan (an awk state machine over a file's bytes: the Java spellings it holds, one finding
;; a line), java_regs (which method names a shim file REGISTERS), java_classes (the classes a file can make instances
;; of) and java_tables (the compiler's JAVA-LANG / HOST-SERVED / JAVA-ARMS tables, read out of analyzer_scope.vs),
;; ported finding for finding. Text is read by byte (.charCodeAt, .-length, .slice), as the awk reads it under LC_ALL=C.
;; A user namespace (Clojure's model).

(ns vs.main.java
  "THE JAVA PRELUDE's scanners — java_scan, java_regs, java_classes, java_tables — in ValueScript (BUILD-CUTOVER §5a
   group 2)."
  (:require [clojure.string :as str]
            [vs.main.compose :as c]
            [vs.main.fs :as fs]
            [vs.main.read :as rd]))

;; ── java_scan ────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- fqcn?
  "awk fqcn: a.b.C — lowercase-led dotted segments, then a capitalized last one."
  [t]
  (boolean (re-matches #"[a-z_][a-zA-Z0-9_]*(\.[a-z_][a-zA-Z0-9_]*)*\.[A-Z][A-Za-z0-9_$]*" t)))

(defn- simple?
  "awk simple: a capitalized simple name."
  [t]
  (boolean (re-matches #"[A-Z][A-Za-z0-9_$]*" t)))

(defn- ident? [t] (boolean (re-matches #"[A-Za-z_$][A-Za-z0-9_$]*" t)))

(def ^:private str-class-re #"[a-z_][a-zA-Z0-9_]*(\.[a-z_][a-zA-Z0-9_]*)*\.[A-Z][A-Za-z0-9_$]*")

(defn- word-byte? [c]
  (or (and (>= c 65) (<= c 90)) (and (>= c 97) (<= c 122)) (and (>= c 48) (<= c 57)) (= c 95) (= c 46) (= c 36)))

(defn- emit-str
  "awk emit_str: each class token a.b.C in a string's text, `Q <fqcn>`, unless the byte before it (in the text left
   after the previous match) is a word byte."
  [s out]
  (loop [s s out out]
    (if-let [m (re-find str-class-re s)]
      (let [t (if (string? m) m (first m))
            i (loop [i 0] (if (= t (.slice s i (+ i (.-length t)))) i (recur (inc i))))
            b (if (pos? i) (.charCodeAt s (dec i)) -1)]
        (recur (.slice s (+ i (.-length t)) (.-length s))
               (if (or (neg? b) (not (word-byte? b))) (conj out (str "Q " t)) out)))
      out)))

(defn- mpos?
  "awk mpos: a member position of the form whose operands sit at depth d."
  [st d]
  (let [k (get (:mk st) d "") c (get (:mc st) d 0)]
    (or (and (= k "memfn") (= c 1)) (and (= k ".") (= c 2)) (and (= k "..") (>= c 2)))))

(defn- out [st line] (update st :out conj line))

(defn- reset-hp [st] (assoc st :head false :pre ""))

(defn- imp-tok
  "awk imp_tok: a token inside an import spec."
  [st t]
  (let [d (:depth st)]
    (cond
      (= d (:imp st)) (if (and (not= t "import") (not= t ":import") (str/includes? t ".")) (out st (str "I " t)) st)
      (and (= "" (get (:gpkg st) d "")) (not (get (:gq st) d false)) (= t "quote")) (assoc-in st [:gq d] true)
      (get (:gq st) d false) (if (str/includes? t ".") (out st (str "I " t)) st)
      (= "" (get (:gpkg st) d "")) (assoc-in st [:gpkg d] t)
      :else (out st (str "I " (get (:gpkg st) d) "." t)))))

(def ^:private interop-words #{"class" "instance?" "type" "supers" "bases" "cast" "class?" "with-open" "line-seq"})

(declare flush-rest)

(defn- flush-tok
  "awk flush: the token read so far, classified."
  [st]
  (let [t (:tok st)
        st (assoc st :tok "")]
    (if (= t "")
      (assoc st :head false)
      (let [quoted (or (= (:pre st) "'") (>= (:qd st) 0))
            depth (:depth st)
            head (:head st)
            st (if (:isrc st)
                 (let [st (assoc st :isrc false)]
                   (if (or (= t "nil") (= t "true") (= t "false") (re-find #"^[-+]?[0-9]" t) (str/starts-with? t ":"))
                     (out st "O lit") st))
                 st)]
        (cond
          (and head (= (:mh st) depth) (not quoted) (ident? t))
          (-> st (assoc :mh -1) (out (str "M " t)) reset-hp)
          :else
          (let [st (if (and head (= (:mh st) depth)) (assoc st :mh -1) st)
                mk (get (:mk st) depth "")
                st (if (and (not head) (not= mk "")) (update-in st [:mc depth] (fnil inc 0)) st)]
            (cond
              (and (not head) (not= mk "") (not quoted) (mpos? st depth) (ident? t))
              (-> st (out (str "M " t)) (assoc :pre ""))

              (and head (not quoted) (or (= t ".") (= t "memfn")))
              (-> st (assoc-in [:mk depth] t) (assoc-in [:mc depth] 0) (cond-> (= t ".") (out "K ..")) reset-hp)

              (and (:bh st) head (not quoted)) (-> st (assoc :bh false) (out (str "B " t)) reset-hp)

              :else
              (let [st (assoc st :bh false)]
                (cond
                  (>= (:imp st) 0) (-> st (imp-tok t) reset-hp)
                  (and (>= (:fd st) 0) (= depth (:fd st)))
                  (-> st (cond-> (and (not= t "&") (not= (:pre st) "^")) (out (str "G " t))) reset-hp)
                  (and (>= (:ep st) 0) (= depth (:ep st))) (reset-hp st)
                  :else
                  (let [a (:after st)
                        st (assoc st :after "")]
                    (cond
                      (= a "catch") (reset-hp st)
                      (= a "deftype") (-> st (out (str "D " t)) (assoc :fw depth) reset-hp)
                      :else (flush-rest (if (= a "instance?") (out st (str "P " t)) st) t quoted))))))))))))

(defn- flush-rest
  "awk flush, after the operand rules: the heads that name a construct, then the token's own shape."
  [st t quoted]
  (let [head (:head st) depth (:depth st)
        st (if (and head (= t "ns") (= depth 1)) (out st "N") st)]
    (cond
      (and head (or (= t "import") (= t ":import")))
      (-> st (assoc :imp depth) (assoc-in [:gpkg depth] "") (assoc-in [:gq depth] false) reset-hp)
      (and head (= t "quote")) (-> st (cond-> (< (:qd st) 0) (assoc :qd (dec depth))) reset-hp)
      (and head (= t "..") (not quoted)) (-> st (out "K ..") (assoc-in [:mk depth] "..") (assoc-in [:mc depth] 0) reset-hp)
      (and head (contains? #{"catch" "thrown?" "thrown-with-msg?" "extend-type"} t)) (-> st (assoc :after "catch") reset-hp)
      (and head (= t "extend-protocol")) (-> st (assoc :ep depth) reset-hp)
      (and head (or (= t "deftype") (= t "defrecord"))) (-> st (assoc :after "deftype" :bd depth) reset-hp)
      :else
      (let [st (if (and head (= t "reify") (not quoted)) (assoc st :bd depth) st)
            st (if (and (not quoted) (or (and head (or (= t "slurp") (= t "spit"))) (= t ":append") (= t ":encoding")))
                 (cond-> (out st (str "O " t)) (or (= t "slurp") (= t "spit")) (assoc :isrc true))
                 st)]
        (if (and head (= t "instance?") (not quoted))
          (-> st (assoc :after "instance?") reset-hp)
          (let [st (if (and (= t "#inst") (not= (:pre st) "^")) (out st (str (if quoted "Q " "F ") "java.util.Date")) st)]
            (if (or (str/starts-with? t ":") (str/starts-with? t "#") (= (:pre st) "^"))
              (reset-hp st)
              (if (and head (not quoted) (re-matches #"\.[A-Za-z_$][A-Za-z0-9_$]*" t))
                (-> st (out (str "M " (.slice t 1 (.-length t)))) reset-hp)
                (let [st (if (and (not quoted) (contains? interop-words t)) (out st (str "K " t)) st)
                      n (.-length t)
                      i (loop [i 0] (cond (>= i n) -1 (= 47 (.charCodeAt t i)) i :else (recur (inc i))))]
                  (reset-hp
                   (cond
                     (and (> i 0) (< i (dec n)))
                     (let [a (.slice t 0 i) b (.slice t (inc i) n)]
                       (cond (fqcn? a) (out st (str (if quoted "Q " "F ") a))
                             (simple? a) (if quoted st (out st (str "S " a " " b)))
                             (and (re-matches #"[a-z][a-z0-9_-]*(\.[a-z0-9_-]+)+" a) (not quoted)) (out st (str "R " a))
                             :else st))
                     (neg? i)
                     (if (and (> n 1) (= 46 (.charCodeAt t (dec n))))
                       (let [a (.slice t 0 (dec n))]
                         (cond (fqcn? a) (out st (str (if quoted "Q " "F ") a))
                               (and (simple? a) (not quoted)) (out st (str "S " a " ."))
                               :else st))
                       (cond (fqcn? t) (out st (str (if quoted "Q " "F ") t))
                             (and (simple? t) (not quoted)) (out st (str "S " t " -"))
                             :else st))
                     :else st)))))))))))

(defn- alnum? [c] (or (and (>= c 65) (<= c 90)) (and (>= c 97) (<= c 122)) (and (>= c 48) (<= c 57))))

(defn- run-end
  "The end of the token bytes from i: a newline, `;`, `\"`, a blank, a comma or a bracket ends them."
  [s i n]
  (loop [j i]
    (if (>= j n)
      n
      (let [c (.charCodeAt s j)]
        (if (or (and (> c 93) (< c 123)) (and (> c 44) (< c 59))
                (not (or (= c 32) (= c 10) (= c 41) (= c 40) (= c 93) (= c 91) (= c 34) (= c 125) (= c 123) (= c 59) (= c 44)
                         (= c 9) (= c 13))))
          (recur (inc j))
          j)))))

(defn- string-run-end
  "The end of the bytes of a string from i that are neither its quote, a backslash nor a newline."
  [s i n]
  (loop [j i] (if (and (< j n) (let [c (.charCodeAt s j)] (not (or (= c 10) (= c 34) (= c 92))))) (recur (inc j)) j)))

(defn- newline-at [s i n]
  (loop [j i] (if (< j n) (if (= 10 (.charCodeAt s j)) j (recur (inc j))) j)))

(defn- count-operand
  "mc[depth]++ when the form at `depth` is a member form (mk[depth] set)."
  [st d]
  (if (not= "" (get (:mk st) d "")) (update-in st [:mc d] (fnil inc 0)) st))

(defn- open-bracket [st ch]
  (let [st (flush-tok st)
        st (if (:isrc st) (cond-> (assoc st :isrc false) (not= ch "(") (out "O lit")) st)
        st (if (and (= (:pre st) "'") (< (:qd st) 0)) (assoc st :qd (:depth st)) st)
        st (if (and (not= (:after st) "") (not= ch "(")) (assoc st :after "") st)
        st (if (not= (:after st) "") (cond-> (assoc st :after "") (= (:after st) "instance?") (out "P (")) st)
        depth (:depth st)
        st (assoc st :bh (and (>= (:bd st) 0) (= depth (:bd st)) (= ch "(")))
        st (if (and (not= "" (get (:mk st) depth "")) (< (:qd st) 0))
             (let [st (update-in st [:mc depth] (fnil inc 0))]
               (if (and (= ch "(") (mpos? st depth)) (assoc st :mh (inc depth)) st))
             st)
        depth (inc depth)
        st (assoc st :depth depth)
        st (if (>= (:fw st) 0)
             (cond-> (assoc st :fw -1) (and (= ch "[") (= depth (inc (:fw st)))) (assoc :fd depth))
             st)
        st (if (>= (:imp st) 0) (-> st (assoc-in [:gpkg depth] "") (assoc-in [:gq depth] false)) st)]
    (assoc st :head (= ch "(") :pre "")))

(defn- close-bracket [st]
  (let [st (assoc (flush-tok st) :isrc false)
        depth (:depth st)
        st (if (and (>= (:fd st) 0) (= depth (:fd st))) (assoc st :fd -1) st)
        st (assoc-in st [:mk depth] "")
        st (if (= (:mh st) depth) (assoc st :mh -1) st)
        depth (dec depth)
        st (assoc st :depth depth)
        st (if (and (>= (:imp st) 0) (< depth (:imp st))) (assoc st :imp -1) st)
        st (if (and (>= (:ep st) 0) (< depth (:ep st))) (assoc st :ep -1) st)
        st (if (and (>= (:bd st) 0) (< depth (:bd st))) (assoc st :bd -1) st)
        st (if (and (>= (:qd st) 0) (<= depth (:qd st))) (assoc st :qd -1) st)]
    (assoc st :pre "")))

(def ^:private start
  "java_scan's state before the first byte. :calm and :lim are settle's."
  {:depth 0 :imp -1 :tok "" :pre "" :head false :qd -1 :after "" :fd -1 :fw -1 :ep -1 :bd -1 :bh false :isrc false :mh -1
   :mk {} :mc {} :gpkg {} :gq {} :out [] :calm true :lim -1})

(defn- at [st depth head pre] (assoc st :depth depth :head head :pre pre))

(defn- settle
  "`st` with :calm — no import spec, no deftype name or fields awaited, no member form (`.`, `..`, memfn) open, nothing
   waiting for its operand — and :lim: at a depth over it no token, bracket or end of a form meets a depth the state
   holds (an open extend-protocol, deftype body, quote, field vector, member head); -1 when it holds none."
  [st]
  (let [m (max (:ep st) (:bd st) (if (>= (:qd st) 0) (inc (:qd st)) -1) (:fd st) (:mh st))]
    (assoc st
           :calm (and (< (:imp st) 0) (< (:fw st) 0) (not (:isrc st)) (= "" (:after st)) (not (:bh st))
                      (every? (fn [e] (= "" (val e))) (:mk st)))
           :lim (if (< m 0) -1 (inc m)))))

(def ^:private words
  "The tokens without a class's shape that flush-tok or flush-rest answers for."
  (into interop-words
        ["ns" "import" ":import" "quote" "catch" "thrown?" "thrown-with-msg?" "extend-type" "extend-protocol" "deftype"
         "defrecord" "reify" "slurp" "spit" ":append" ":encoding" "memfn" "#inst"]))

(def ^:private word-lengths
  "The lengths `words` has for each first byte: most tokens are told from them without a copy of their text."
  (reduce (fn [m w] (update m (.charCodeAt w 0) (fnil conj #{}) (.-length w))) {} words))

(defn- word? [src c i j]
  (and (contains? (get word-lengths c #{}) (- j i)) (contains? words (.slice src i j))))

(defn- dot? [s i j] (loop [k i] (cond (>= k j) false (= (.charCodeAt s k) 46) true :else (recur (inc k)))))

(defn- plain?
  "Can the token at [i, j) of `src`, its first byte `c`, hold no finding in a calm state? A finding is one of `words`, a
   token led by a capital or a dot, or one led by a small letter or _ with a dot in it."
  [src c i j]
  (cond
    (and (>= c 97) (<= c 122)) (not (or (word? src c i j) (dot? src i j)))
    (= c 95) (not (dot? src i j))
    (or (= c 58) (= c 35)) (not (word? src c i j))
    :else (not (or (= c 46) (and (>= c 65) (<= c 90))))))

(defn- string-end
  "The place of the quote that ends the string whose text starts at i, or n."
  [s i n]
  (loop [j i]
    (if (< j n)
      (let [c (.charCodeAt s j)] (cond (= c 34) j (= c 92) (recur (+ j 2)) :else (recur (inc j))))
      n)))

(defn- class-dot?
  "Has [i, j) a dot before a capital, as every class token has?"
  [s i j]
  (loop [k i]
    (cond (>= (inc k) j) false
          (and (= (.charCodeAt s k) 46) (let [c (.charCodeAt s (inc k))] (and (>= c 65) (<= c 90)))) true
          :else (recur (inc k)))))

(defn- reader-mark? [c] (or (= c 40) (= c 34) (= c 123) (= c 95) (= c 39) (= c 63)))

(defn java-scan
  "The Java spellings in the source `src`, one finding a line, in order — vs-wasm-leg java_scan's awk, kind for kind:
   N (an ns form) · F <fqcn> (a class token outside strings) · Q <fqcn> (in a string or a quoted form) · S <C> <m|.|->
   (a simple capitalized token: C/m, C. or C) · M <m> (a `(.m` head; a member of `(. x m)`, `(.. x m …)`, `(memfn m)`)
   · K <word> · I <fqcn> (an import spec) · R <ns> (a lowercase-dotted namespace of ns/name) · D <T> (a deftype /
   defrecord name) · G <f> (one of its fields) · P <x> (instance?'s first operand) · O <slurp|spit|:append|:encoding|lit>
   · B <m> (a method a deftype / defrecord / reify of the file defines). Lines are awk's records: a string's state
   carries across them, an escape and a character literal never do.

   Every library a program requires is read here at every compile, so the common bytes go past the state map: a token
   that can hold no finding (plain?), a bracket, a string, a blank. The map is asked where one of its rules can apply:
   `calm` says that none of its open forms takes the next token (settle), and at a depth over `lim` no form of it ends."
  [src]
  (let [n (.-length src)]
    (loop [i 0 depth 0 head false pre "" calm true lim -1 st start]
      (if (>= i n)
        (:out st)
        (let [c (.charCodeAt src i)]
          (cond
            (or (= c 32) (= c 9) (= c 13) (= c 44)) (recur (inc i) depth false "" calm lim st)
            (= c 10) (recur (inc i) depth false pre calm lim st)
            (= c 59) (recur (newline-at src i n) depth false pre calm lim st)

            (or (= c 40) (= c 91) (= c 123))
            (if (and calm (> depth lim) (not= pre "'"))
              (recur (inc i) (inc depth) (= c 40) "" calm lim st)
              (let [st (settle (open-bracket (at st depth head pre) (cond (= c 40) "(" (= c 91) "[" :else "{")))]
                (recur (inc i) (:depth st) (:head st) (:pre st) (:calm st) (:lim st) st)))

            (or (= c 41) (= c 93) (= c 125))
            (if (and calm (> depth lim))
              (recur (inc i) (dec depth) false "" calm lim st)
              (let [st (settle (close-bracket (at st depth head pre)))]
                (recur (inc i) (:depth st) (:head st) (:pre st) (:calm st) (:lim st) st)))

            (= c 34)
            (let [st (if calm st (settle (count-operand (assoc (at st depth false pre) :isrc false) depth)))
                  a (inc i)
                  j (string-end src a n)]
              (if (>= j n)
                (:out st)
                (recur (inc j) depth false pre (:calm st) (:lim st)
                       (if (class-dot? src a j) (assoc st :out (emit-str (.slice src a j) (:out st))) st))))

            (= c 92)
            (let [st (if calm st (settle (count-operand (assoc (at st depth false pre) :isrc false) depth)))
                  j (if (or (>= (inc i) n) (= 10 (.charCodeAt src (inc i)))) i (inc i))
                  j (loop [j j] (if (and (< (inc j) n) (alnum? (.charCodeAt src (inc j)))) (recur (inc j)) j))]
              (recur (inc j) depth false "" (:calm st) (:lim st) st))

            (or (= c 39) (= c 96) (= c 126) (= c 64) (= c 94))
            (recur (inc i) depth head (.slice src i (inc i)) calm lim st)

            (and (= c 35) (< (inc i) n) (reader-mark? (.charCodeAt src (inc i))))
            (recur (inc i) depth head pre calm lim st)

            :else
            (let [j (run-end src (if (and (= c 35) (< (inc i) n) (= 35 (.charCodeAt src (inc i)))) (+ i 2) (inc i)) n)]
              (if (and calm (> depth lim) (plain? src c i j))
                (recur j depth false "" calm lim st)
                (let [st (settle (flush-tok (assoc (at st depth head pre) :tok (.slice src i j))))]
                  (recur j (:depth st) (:head st) (:pre st) (:calm st) (:lim st) st))))))))))

;; ── cached reads ─────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- text
  "The bytes of the file `p` (\"\" when it cannot be read), kept in the context's memo: the class trees are read once
   per context, as the bash's greps re-read them per call."
  [ctx p]
  (c/memo ctx [:text p] (fn [] (or (c/read-source ctx p) ""))))

;; ── java_tables, java_builtin ────────────────────────────────────────────────────────────────────────────────────────

(defn- block-lines
  "The lines of `src` between a line starting `;; BEGIN <name>` and one starting `;; END <name>`."
  [src name]
  (loop [ls (rd/source-lines src) on false out []]
    (if (empty? ls)
      out
      (let [l (first ls)]
        (cond (str/starts-with? l (str ";; BEGIN " name)) (recur (rest ls) true out)
              (str/starts-with? l (str ";; END " name)) (recur (rest ls) false out)
              on (recur (rest ls) on (conj out l))
              :else (recur (rest ls) on out))))))

(declare java-tables*)

(defn java-tables
  "java_tables: the compiler's own tables, read out of src/vs/analyzer_scope.vs — :lang {Name fqcn} (JAVA-LANG: the
   default imports, java.lang.<Name> unless the row names another package), :served #{method} (HOST-SERVED),
   :arms #{\"C/m\"} (JAVA-ARMS), :bare {Name fqcn} (bare-class-name's rows)."
  [ctx]
  (c/memo ctx [:java-tables] (fn [] (java-tables* ctx))))

(defn- java-tables*
  [ctx]
  (let [src (text ctx (str (:vsroot ctx) "/src/vs/analyzer_scope.vs"))
        lang (into {} (for [l (block-lines src "JAVA-LANG")
                            m (re-seq #"\(= nm \"([A-Za-z0-9_$]+)\"\)( \"([a-z][a-z0-9_.]*\.[A-Za-z0-9_$]+)\")?" l)]
                        [(nth m 1) (or (nth m 3) (str "java.lang." (nth m 1)))]))
        served (set (for [l (block-lines src "HOST-SERVED") m (re-seq #"\(= m \"([A-Za-z0-9_]+)\"\)" l)] (nth m 1)))
        arms (set (for [l (block-lines src "JAVA-ARMS") m (re-seq #"\"([A-Z][A-Za-z]*/[A-Za-z]+)\"" l)] (nth m 1)))
        bare-lines (let [ls (drop-while (fn [l] (not (str/includes? l "(defn bare-class-name"))) (rd/source-lines src))]
                     (concat (take-while (fn [l] (not (str/includes? l ":else nil))"))) ls)
                             (take 1 (drop-while (fn [l] (not (str/includes? l ":else nil))"))) ls))))
        bare (into {} (for [l bare-lines
                            m (re-seq #"\(= nm \"([A-Za-z0-9_$]+)\"\) \"([a-z][a-z0-9_.]*\.[A-Za-z0-9_$]+)\"" l)]
                        [(nth m 1) (nth m 2)]))]
    {:lang lang :served served :arms arms :bare bare}))

(def ^:private builtin-prefixes
  [["L." "clojure.lang."] ["J." "java.lang."] ["U." "java.util."] ["C." "java.util.concurrent."]
   ["R." "java.util.regex."] ["I." "java.io."]])

(declare java-builtin*)

(defn java-builtin
  "java_builtin: the built-in classes — vs.interop's own table (builtin-text in src/vs/interop.vs), each row's first
   word with its prefix expanded (L. clojure.lang., J. java.lang., U. java.util., C. java.util.concurrent.,
   R. java.util.regex., I. java.io.) — whose instances exist with no class file loaded."
  [ctx]
  (c/memo ctx [:java-builtin] (fn [] (java-builtin* ctx))))

(defn- java-builtin*
  [ctx]
  (let [src (text ctx (str (:vsroot ctx) "/src/vs/interop.vs"))
        ls (take-while (fn [l] (not (str/starts-with? l "(defn ")))
                       (rest (drop-while (fn [l] (not (str/starts-with? l "(def builtin-text"))) (rd/source-lines src))))]
    (vec (keep (fn [l]
                 (let [l (str/replace-first l #"^[ \t]*\[?\"?" "")
                       w (first (str/split (str/trim l) #"[ \t]+"))]
                   (when (and w (or (re-matches #"[LJUCRI]\.[A-Za-z0-9_$]+" w)
                                    (re-matches #"[a-z][a-z0-9.]*\.[A-Z][A-Za-z0-9_$]*" w)))
                     (or (some (fn [[p full]] (when (str/starts-with? w p) (str full (.slice w 2 (.-length w))))) builtin-prefixes)
                         w))))
               ls))))

;; ── java_roots ───────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- jsrc [ctx] (or (c/env ctx "VS_JAVA_SRC") (str (:vsroot ctx) "/src")))

(defn java-roots
  "java_roots: what the Java spellings of the file load, in order — [\"NS\"] when it has an ns form; [\"F\" path] for
   vs.interop, then for each class / namespace the text names [\"L\" class] and [\"F\" its file] when the file exists;
   then [\"M\" method] for each method rule (4) looks up. A method that is a field of a deftype of the file, or a method
   block of its deftype / defrecord / reify, loads nothing."
  [ctx file]
  (let [findings (map (fn [l] (str/split l #" ")) (java-scan (or (c/read-source ctx file) "")))]
    (if (empty? findings)
      []
      (let [{:keys [lang served arms bare]} (java-tables ctx)
            quoted (not= "0" (or (c/env ctx "VS_JAVA_QUOTED") "1"))
            vs? (fn [x] (str/starts-with? x "vs."))
            st (reduce
                (fn [st [k a b]]
                  (let [cls (fn [st x] (if (contains? (:seen st) x) st
                                           (-> st (update :seen conj x) (update :order conj ["C" x]) (update :ncls inc))))]
                    (case k
                      "N" (assoc st :ns true)
                      "D" (update st :dt conj a)
                      "G" (update st :fld conj a)
                      "B" (update st :blk conj a)
                      "P" (update st :inst conj a)
                      ("F" "I") (if (vs? a) st (cls (assoc st :interop true) a))
                      "Q" (if (and quoted (not (vs? a))) (cls st a) st)
                      "S" (cond (contains? arms (str a "/" b)) st
                                (contains? lang a) (cls (assoc st :interop true) (get lang a))
                                (contains? bare a) (cls (assoc st :interop true) (get bare a))
                                :else st)
                      "M" (if (or (contains? served a) (contains? (:mseen st) a)) st
                              (-> st (update :mseen conj a) (update :mcall conj a)))
                      "K" (assoc st :interop true)
                      "R" (cond (= a "vs.interop") (assoc st :interop true)
                                (and (not (vs? a)) (not (contains? (:seen st) (str "R " a))))
                                (-> st (update :seen conj (str "R " a)) (update :order conj ["R" a]))
                                :else st)
                      "O" (cond (or (= a "slurp") (= a "spit")) (assoc st :io true)
                                (= a "lit") (assoc st :iolit true)
                                :else (assoc st :ioopt true))
                      st)))
                {:seen #{} :order [] :ncls 0 :dt #{} :fld #{} :blk #{} :inst [] :mseen #{} :mcall [] :interop false}
                findings)
            st (if (some (fn [x] (not (contains? (:dt st) x))) (:inst st)) (assoc st :interop true) st)
            calls (remove (fn [m] (contains? (:fld st) m)) (:mcall st))
            st (if (seq calls) (assoc st :interop true) st)
            meth (vec (remove (fn [m] (contains? (:blk st) m)) calls))
            st (if (and (:io st) (or (:interop st) (:ioopt st) (pos? (:ncls st)) (:iolit st)))
                 (cond-> (assoc st :interop true)
                   (not (contains? (:seen st) "R clojure.java.io")) (update :order conj ["R" "clojure.java.io"]))
                 st)
            root (jsrc ctx)]
        (vec (concat
              (when (:ns st) [["NS"]])
              (when (or (:interop st) (seq meth)) [["F" (str (:vsroot ctx) "/src/vs/interop.vs")]])
              (mapcat (fn [[k x]]
                        (if (= k "C")
                          ;; the class's file under the Java root, else under a VS_JAVA_ROOTS directory (colon-separated:
                          ;; a TeaVM sister seat's generated namespaces, GenSeat's <seat>.vs-src), so
                          ;; a library that only imports a class the seat serves loads it as it loads a java.* class
                          (let [rel (str "/" (str/replace x "." "/") ".vs")
                                p (some (fn [r] (let [p (str r rel)] (when (c/file? ctx p) p)))
                                        (cons root (fs/colon-fields (or (c/env ctx "VS_JAVA_ROOTS") ""))))]
                            (if p [["L" x] ["F" p]] [["L" x]]))
                          (let [p (str root "/" (c/ns-rel x) ".vs")]
                            (when (c/file? ctx p) [["F" p]]))))
                      (:order st))
              (map (fn [m] ["M" m]) meth)))))))

;; ── java_regs, java_classes ──────────────────────────────────────────────────────────────────────────────────────────

(defn- regs-of
  "java_regs over one file: the names the source `src` REGISTERS that `want` (a predicate) accepts, in the order the awk
   finds them."
  [want src]
  (let [n (.-length src)
        reg (fn [st m] (if (contains? (:got st) m) st (-> st (update :got conj m) (update :out conj m))))
        fstr (fn [st s]
               (let [d (:depth st)
                     st (cond (and (:pv st) (= d (inc (:pd st)))) (-> st (assoc :pv false) (cond-> (:pk st) (reg (:pend st))) (assoc :pend ""))
                              (and (not= "" (:pend st)) (= d (:pd st))) (assoc st :pend "")
                              :else st)
                     st (if (want s)
                          (assoc st :pend s :pd d :pk (and (= "{" (get (:kind st) d)) (even? (get (:cnt st) d 0))))
                          st)]
                 (update-in st [:cnt d] (fnil inc 0))))
        ftok (fn [st]
               (let [t (:tok st) st (assoc st :tok "")]
                 (if (= t "")
                   st
                   (let [d (:depth st)
                         st (cond
                              (and (:pv st) (= d (inc (:pd st))))
                              (-> st (assoc :pv false) (cond-> (or (= t "fn") (= t "fn*") (:pk st)) (reg (:pend st))) (assoc :pend ""))
                              (and (not= "" (:pend st)) (= d (:pd st)))
                              (-> st (cond-> (and (:pk st) (not (re-find #"^[-+]?[0-9]" t)) (not (str/starts-with? t ":"))
                                                  (not (str/starts-with? t "\\")) (not= t "nil") (not= t "true") (not= t "false"))
                                       (reg (:pend st)))
                                  (assoc :pend ""))
                              :else st)]
                     (update-in st [:cnt d] (fnil inc 0))))))
        opener (fn [st ch]
                 (let [d (:depth st)
                       st (if (and (:pv st) (= d (inc (:pd st)))) (-> st (assoc :pv false) (cond-> (:pk st) (reg (:pend st))) (assoc :pend "")) st)
                       st (if (and (not= "" (:pend st)) (= d (:pd st)))
                            (if (and (= ch "(") (not (:hp st)))
                              (assoc st :pv true)
                              (-> st (cond-> (= ch "(") (reg (:pend st))) (assoc :pend "")))
                            st)
                       d (inc d)]
                   (-> st (assoc :depth d) (assoc-in [:kind d] (if (and (= ch "{") (:hp st)) "#{" ch)) (assoc-in [:cnt d] 0) (assoc :hp false))))
        closer (fn [st]
                 (let [d (:depth st)
                       st (if (and (:pv st) (= d (inc (:pd st)))) (-> st (assoc :pv false) (cond-> (:pk st) (reg (:pend st))) (assoc :pend "")) st)
                       st (if (and (not= "" (:pend st)) (= d (:pd st))) (assoc st :pend "") st)
                       d (if (> d 0) (dec d) d)]
                   (-> st (assoc :depth d) (update-in [:cnt d] (fnil inc 0)))))
        eol (fn [st] (if (:ins st) (update st :sbuf str "\n") (ftok st)))]
    (loop [i 0
           st {:depth 0 :ins false :tok "" :sbuf "" :pend "" :pv false :hp false :rx false :pd 0 :pk false
               :cnt {0 0} :kind {0 "("} :got #{} :out []}]
      (if (>= i n)
        (:out (if (and (pos? n) (not= 10 (.charCodeAt src (dec n)))) (eol st) st))
        (let [c (.charCodeAt src i)
              nx (if (< (inc i) n) (.charCodeAt src (inc i)) 10)]
          (cond
            (= c 10) (recur (inc i) (eol st))
            (:ins st)
            (cond
              (= c 92) (if (= nx 10)
                         (recur (inc i) (update st :sbuf str "\\"))
                         (recur (+ i 2) (update st :sbuf str (.slice src i (+ i 2)))))
              (= c 34) (recur (inc i) (-> st (assoc :ins false) (fstr (if (:rx st) "" (:sbuf st))) (assoc :sbuf "")))
              :else (let [j (string-run-end src i n)] (recur j (update st :sbuf str (.slice src i j)))))
            (= c 59) (recur (newline-at src i n) (ftok st))
            (and (= c 92) (= "" (:tok st)))
            (let [j (if (= nx 10) i (inc i))
                  j (loop [j j] (if (and (< (inc j) n) (alnum? (.charCodeAt src (inc j)))) (recur (inc j)) j))]
              (recur (inc j) (ftok (assoc st :tok (.slice src i (min n (inc j)))))))
            (= c 34) (recur (inc i) (-> st ftok (assoc :ins true :rx (:hp st) :hp false :sbuf "")))
            (or (= c 32) (= c 9) (= c 13) (= c 44)) (recur (inc i) (ftok st))
            (or (= c 40) (= c 91) (= c 123)) (recur (inc i) (opener (ftok st) (cond (= c 40) "(" (= c 91) "[" :else "{")))
            (or (= c 41) (= c 93) (= c 125)) (recur (inc i) (closer (ftok st)))
            (and (= "" (:tok st)) (contains? #{39 96 126 64 94} c)) (recur (inc i) st)
            (and (= "" (:tok st)) (= c 35) (contains? #{40 123 34} nx)) (recur (inc i) (assoc st :hp true))
            (and (= "" (:tok st)) (= c 35) (contains? #{95 39} nx)) (recur (+ i 2) st)
            :else (let [j (max (inc i) (run-end src i n))] (recur j (update st :tok str (.slice src i j))))))))))

(defn java-regs
  "java_regs: which of the method names `names` each file REGISTERS — a string \"m\" that is a map key whose value is
   not a literal, or that a (fn …) / #(…) follows — as [name file] pairs, file by file."
  [ctx names files]
  ;; regs-of only ever asks whether a string the source holds is wanted, so its answer is that of the wanted names the
  ;; file quotes ("m" in its text): the scan is kept per file and per that set. MEASURED before (2026-12-05,
  ;; usermanager on the default core, ~250 Clojure libraries): compose runs java-libs once per library and each run
  ;; scanned the candidate class files again here (gdb, two samples: java-libs -> java-regs -> regs-of)
  ;; K6: the scan is kept per FILE, every name it registers, and the wanted set filters it: each library asks a different
  ;; set, so a key of (file, wanted names) missed once per library (run 11: 52 s, 24 s and 7 s of compose in this scan)
  (let [want (set names)]
    (vec (mapcat (fn [f]
                   (let [t (text ctx f)]
                     (if (not (some (fn [m] (not (neg? (.indexOf t (str "\"" m "\""))))) want))
                       []
                       (map (fn [m] [m f])
                            (filter (fn [m] (contains? want m))
                                    (c/memo ctx [:regs-of f] (fn [] (regs-of (fn [_] true) t))))))))
                 files))))

(def ^:private make-re
  #"(new-object|construct\*?|throwable|throw!|:vs-type)[ \t\r\f\v]+\"([A-Za-z_][A-Za-z0-9_.$]*)\"")

(defn- registered-ctor-classes
  "java_classes' awk over one source: the class of each `(register-class! \"C\" …)` that carries a :ctor."
  [src]
  (let [n (.-length src)
        ftok (fn [st]
               (let [t (:tok st) st (assoc st :tok "")]
                 (if (= t "")
                   st
                   (let [st (if (:hd st)
                                (let [st (assoc st :hd false)]
                                  (if (and (< (:rd st) 0) (re-find #"(^|/)register-class!$" t)) (assoc st :rd (:d st) :rc "" :rk false) st))
                                st)]
                     (if (and (>= (:rd st) 0) (= t ":ctor")) (assoc st :rk true) st)))))
        eol (fn [st] (if (:ins st) (update st :sb str "\n") (ftok st)))]
    (loop [i 0 st {:d 0 :ins false :tok "" :rd -1 :hd false :rc "" :rk false :sb "" :out []}]
      (if (>= i n)
        (:out (if (and (pos? n) (not= 10 (.charCodeAt src (dec n)))) (eol st) st))
        (let [c (.charCodeAt src i)
              nx (if (< (inc i) n) (.charCodeAt src (inc i)) 10)]
          (cond
            (= c 10) (recur (inc i) (eol st))
            (:ins st) (cond (= c 92) (recur (if (= nx 10) (inc i) (+ i 2)) st)
                            (= c 34) (recur (inc i) (-> st (assoc :ins false)
                                                        (cond-> (and (>= (:rd st) 0) (= (:d st) (:rd st)) (= "" (:rc st))) (assoc :rc (:sb st)))
                                                        (assoc :sb "")))
                            :else (let [j (string-run-end src i n)] (recur j (update st :sb str (.slice src i j)))))
            (= c 59) (recur (newline-at src i n) (ftok st))
            (and (= c 92) (= "" (:tok st)))
            (let [j (if (= nx 10) i (inc i))
                  j (loop [j j] (if (and (< (inc j) n) (alnum? (.charCodeAt src (inc j)))) (recur (inc j)) j))]
              (recur (inc j) (assoc st :hd false)))
            (= c 34) (recur (inc i) (-> st ftok (assoc :hd false :ins true :sb "")))
            (or (= c 32) (= c 9) (= c 13) (= c 44)) (recur (inc i) (ftok st))
            (or (= c 40) (= c 91) (= c 123)) (recur (inc i) (-> st ftok (update :d inc) (assoc :hd (= c 40))))
            (or (= c 41) (= c 93) (= c 125))
            (let [st (ftok st)
                  st (if (and (>= (:rd st) 0) (= (:d st) (:rd st)))
                       (-> st (cond-> (and (:rk st) (not= "" (:rc st))) (update :out conj (:rc st))) (assoc :rd -1))
                       st)]
              (recur (inc i) (-> st (update :d dec) (assoc :hd false))))
            :else (let [j (max (inc i) (run-end src i n))] (recur j (update st :tok str (.slice src i j))))))))))

(defn java-classes
  "java_classes: the classes whose instances the files can make — every `new-object` / `construct` / `throwable` /
   `throw!` / `:vs-type` \"C\" literal, file by file and line by line; then the class of every `(register-class! \"C\"
   …)` that carries a :ctor."
  [ctx files]
  ;; each file's two scans once per context (both callers pour the answer into a set). MEASURED before (2026-12-05,
  ;; usermanager on the default core, ~250 Clojure libraries): compose runs java-libs once per library, and each run
  ;; scanned the Java prelude's sources again, character by character — 30+ min of the front in registered-ctor-classes
  ;; (gdb: compile-cache-key → compose → java-libs → java-classes) before any compile
  (let [lits (fn [f] (c/memo ctx [:java-class-lits f]
                             (fn [] (vec (for [l (rd/source-lines (text ctx f)) m (re-seq make-re l)] (nth m 2))))))
        ctors (fn [f] (c/memo ctx [:java-ctor-classes f]
                              (fn [] (let [s (text ctx f)]
                                       ;; the scan answers only `(register-class! "C" …)` forms: a source without the
                                       ;; name has none
                                       (if (neg? (.indexOf s "register-class!")) [] (registered-ctor-classes s))))))]
    (vec (concat (mapcat lits files) (mapcat ctors files)))))

;; ── java_libs ────────────────────────────────────────────────────────────────────────────────────────────────────────

(declare vs-files-under*)

(defn- vs-files-under
  "Every *.vs file under the directory `d`, recursively (grep -r --include='*.vs'), kept in the context's memo."
  [ctx d]
  (c/memo ctx [:vs-files d] (fn [] (vs-files-under* ctx d))))

(defn- vs-files-under*
  [ctx d]
  (let [names (fs/list-names (fs/absolute (:pwd ctx) d))]
    (vec (mapcat (fn [nm]
                   (let [p (str d "/" nm)]
                     (cond (c/directory? ctx p) (vs-files-under* ctx p)
                           (and (str/ends-with? nm ".vs") (c/file? ctx p)) [p]
                           :else [])))
                 names))))

(defn- ns-name-line
  "The namespace a file's first `(ns NAME` line names (sed's `s/^[ \\t]*(ns[ \\t]\\{1,\\}\\([^ \\t()]*\\).*/\\1/p`), or nil."
  [src]
  (some (fn [l] (when-let [m (re-find #"^[ \t]*\(ns[ \t]+([^ \t()]*)" l)] (nth m 1))) (rd/source-lines src)))

(defn- shim-trees
  "The trees under the Java root `root` that rule (4) reads for registering files: a directory, but vs/, holding a
   file that registers a class (`register-class!`) — the host-API shims (java/, js/, clojure/, goog/). The apps and
   libraries the root also holds (edit/, repl/, term/, hosts/, veil/, …) register methods of their own and are no
   shim: MEASURED before (2026-12-05 11:42 PM ET, usermanager on the default core): src/edit's veil.app.server — a
   string-keyed route map whose keys match called methods (`end`), no register-class! — was composed into the
   program and failed the session on its js/JSON.stringify. Kept in the context's memo."
  [ctx root]
  (c/memo ctx [:shim-trees root]
          (fn []
            (vec (filter (fn [d] (and (not= "vs" (fs/basename d))
                                      (some (fn [f] (not (neg? (.indexOf (text ctx f) "register-class!")))) (vs-files-under ctx d))))
                         (fs/glob-dirs (:pwd ctx) root ""))))))

(defn java-libs
  "java_libs: the files THE JAVA PRELUDE compiles in front of the file, each after the libraries it requires, each once
   and never one the artifact carries — the class rules' files, then rule (4)'s registering files of live classes to a
   fixpoint (java.lang.Object's own toString / equals / hashCode / getClass last, and only where nothing loaded
   registers them) — then \"NS\" when the file has an ns form."
  [ctx file]
  (let [root (jsrc ctx)
        roots (java-roots ctx file)
        ;; a namespace the artifact carries, or THE SERVED STREAM of this compile does (run 0 of its link: THE JAVA
        ;; PRELUDE SERVED) — it links by name, its source never compiled in front
        carried? (fn [ns] (or (c/art-has-ns? ctx ns) (c/eve-stream-has-ns? ctx ns)))
        state (volatile! {:seen #{} :out []})
        seen? (fn [p] (contains? (:seen @state) p))
        add-out (fn [p] (vswap! state (fn [s] (-> s (update :seen conj p) (update :out conj p)))))
        req (fn req [f]
              (doseq [r (c/requires-of ctx f)]
                (let [p (str root "/" (c/ns-rel r) ".vs")]
                  (when (and (c/file? ctx p) (not (seen? p)) (not (carried? r)))
                    (vswap! state update :seen conj p)
                    (req p)
                    (vswap! state update :out conj p)))))
        add (fn [f]
              (when-not (seen? f)
                (let [n (ns-name-line (text ctx f))]
                  (when-not (and n (not= n "") (carried? n))
                    (req f)
                    (when-not (seen? f) (add-out f))))))
        named (atom [])
        _ (doseq [[k x] roots]
            (case k
              "F" (add x)
              "L" (swap! named conj x)
              nil))
        meths (vec (keep (fn [[k x]] (when (= k "M") x)) roots))
        live-files (fn [ms]
                     (when (seq ms)
                       (let [;; a Clojure-dialect file reads no JavaScript host's API: the js/ and goog/ shims are THE CLJS
                             ;; PRELUDE's (cljs-libs), which a .clj program never takes. MEASURED before (K6, usermanager,
                             ;; 2026-12-09): vs.cljs, vs.cljs.json, js.JSON and js.console (175 forms) compiled in front of
                             ;; the Clojure program, which names no js/ symbol — this rule's registering files of called
                             ;; method names
                             trees (if (= "clj" (c/file-dialect ctx file))
                                     (filterv (fn [d] (not (contains? #{"js" "goog"} (fs/basename d)))) (shim-trees ctx root))
                                     (shim-trees ctx root))
                             ;; a file naming one of `ms` as a string literal: the regex "(m1|m2|…)" was this, a
                             ;; substring test per name (the names are Java identifiers), which needs no regex walk of
                             ;; every class file at every library's java-libs
                             quoted (mapv (fn [m] (str "\"" m "\"")) ms)
                             cands (sort (filter (fn [f] (and (not (seen? f))
                                                              (let [t (text ctx f)] (some (fn [q] (not (neg? (.indexOf t q)))) quoted))))
                                                 (mapcat (fn [d] (vs-files-under ctx d)) trees)))
                             regf (vec (sort (distinct (map second (java-regs ctx ms cands)))))]
                         (when (seq regf)
                           (let [fcls (into {} (map (fn [f] [f (vec (map (fn [m] (nth m 1))
                                                                         (mapcat (fn [l] (re-seq #"register-class![ \t\r\f\v]+\"([^\"]+)\"" l)) (rd/source-lines (text ctx f)))))])
                                                    regf))
                                 live (atom (set (concat (java-builtin ctx) @named (java-classes ctx (into [file] (:out @state))))))]
                             (loop []
                               (let [more (reduce (fn [more f]
                                                    (if (or (seen? f)
                                                            (not (or (empty? (get fcls f)) (some (fn [cl] (contains? @live cl)) (get fcls f)))))
                                                      more
                                                      (let [n0 (count (:out @state))]
                                                        (add f)
                                                        (if (> (count (:out @state)) n0)
                                                          (do (swap! live into (java-classes ctx (subvec (:out @state) n0))) true)
                                                          more))))
                                                  false regf)]
                                 (when more (recur)))))))))
        objects #{"toString" "equals" "hashCode" "getClass"}]
    (when (seq meths)
      (live-files (vec (remove objects meths)))
      (let [obj (vec (filter objects meths))]
        (when (seq obj)
          (let [regd (set (map first (java-regs ctx obj (into [file] (:out @state)))))]
            (live-files (vec (remove regd obj)))))))
    (vec (concat (:out @state) (when (some (fn [[k]] (= k "NS")) roots) ["NS"])))))

;; ── THE CLJS PRELUDE (cljs_libs), which reads the shims through java_regs ────────────────────────────────────────────

(defn cljs-libs
  "cljs_libs, THE CLJS PRELUDE: nothing unless one of the files is cljs (file_dialect); else vs.cljs (and its string
   and seq parts), then the js/ shims the cljs files' spellings need — a global js/X: src/js/X.vs, else the first of
   src/js/globals.vs, src/js/*.vs, src/vs/dom.vs that registers X; a goog name: the library of its longest prefix;
   a method or property: each src/js file that registers it (java_regs) — each after the libraries it requires
   (lib_chain), each once."
  [ctx files]
  (let [cf (filter (fn [f] (= "cljs" (c/file-dialect ctx f))) files)]
    (if (empty? cf)
      []
      (let [v (:vsroot ctx)
            js (str v "/src/js")
            js-files (map (fn [d] d) (filter (fn [p] (c/file? ctx p))
                                             (map (fn [nm] (str js "/" nm))
                                                  (sort (filter (fn [nm] (and (str/ends-with? nm ".vs") (not (str/starts-with? nm "."))))
                                                                (fs/list-names (fs/absolute (:pwd ctx) js)))))))
            findings (map (fn [l] (let [i (.indexOf l " ")] (if (neg? i) [l ""] [(subs l 0 i) (subs l (inc i))])))
                          (rd/scan (map (fn [f] (text ctx f)) cf)))
            registers? (fn [p x] (str/includes? (text ctx p) (str "(j/register-global! \"" x "\"")))
            want (reduce
                  (fn [want [k x]]
                    (case k
                      "G" (let [p (str js "/" x ".vs")]
                            (if (c/file? ctx p)
                              (conj want p)
                              (if-let [q (some (fn [q] (when (registers? q x) q))
                                               (concat [(str js "/globals.vs")] js-files [(str v "/src/vs/dom.vs")]))]
                                (conj want q)
                                want)))
                      "N" (loop [p x]
                            (if (= p "")
                              want
                              (if-let [l (c/lib-path ctx p)]
                                (conj want l)
                                (recur (let [i (loop [i (dec (count p))] (cond (neg? i) -1 (= \. (nth p i)) i :else (recur (dec i))))]
                                         (if (neg? i) "" (subs p 0 i)))))))
                      want))
                  [(str v "/src/vs/cljs.vs") (str v "/src/vs/cljs/string.vs") (str v "/src/vs/cljs/seq.vs")]
                  findings)
            names (vec (keep (fn [[k x]] (when (= k "M") x)) findings))
            want (if (seq names) (into want (map second (java-regs ctx names js-files))) want)]
        (first (reduce (fn [[out seen] w]
                         (reduce (fn [[out seen] l] (if (contains? seen l) [out seen] [(conj out l) (conj seen l)]))
                                 [out seen] (conj (c/lib-chain ctx w) w)))
                       [[] #{}] want))))))
