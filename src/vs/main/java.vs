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

;; The token shapes below are byte loops over exactly the regexes they replaced (named in each docstring): java-scan asks
;; them of every token of every file it reads, and a regex there led compose's frames for minutes (K6 run 15,
;; 2026-12-16, gdb: java-scan -> flush-tok -> flush-rest -> re-matches).
(defn- upper? [c] (and (>= c 65) (<= c 90)))
(defn- lower? [c] (and (>= c 97) (<= c 122)))
(defn- letter? [c] (or (upper? c) (lower? c)))
(defn- digit? [c] (and (>= c 48) (<= c 57)))

(defn- run-of?
  "Do the bytes of `t` in [i, j) all answer (ok? c)?"
  [t i j ok?]
  (loop [k i] (cond (>= k j) true (ok? (.charCodeAt t k)) (recur (inc k)) :else false)))

(defn- simple-at?
  "[A-Z][A-Za-z0-9_$]* over the bytes of `t` in [i, j)."
  [t i j]
  (and (< i j) (upper? (.charCodeAt t i))
       (run-of? t (inc i) j (fn [c] (or (letter? c) (digit? c) (= c 95) (= c 36))))))

(defn- fqcn?
  "awk fqcn: a.b.C — lowercase-led dotted segments, then a capitalized last one:
   [a-z_][a-zA-Z0-9_]*(\\.[a-z_][a-zA-Z0-9_]*)*\\.[A-Z][A-Za-z0-9_$]* (no segment holds a dot, so the split at the
   dots is the regex's only one)."
  [t]
  (let [n (.-length t)
        l (loop [k (dec n)] (cond (< k 0) -1 (= 46 (.charCodeAt t k)) k :else (recur (dec k))))]
    (and (> l 0)
         (simple-at? t (inc l) n)
         (loop [i 0]
           (let [e (loop [k i] (if (and (< k l) (not= 46 (.charCodeAt t k))) (recur (inc k)) k))]
             (if (and (< i e)
                      (let [c (.charCodeAt t i)] (or (lower? c) (= c 95)))
                      (run-of? t (inc i) e (fn [c] (or (letter? c) (digit? c) (= c 95)))))
               (if (= e l) true (recur (inc e)))
               false))))))

(defn- simple?
  "awk simple: a capitalized simple name, [A-Z][A-Za-z0-9_$]*."
  [t]
  (simple-at? t 0 (.-length t)))

(defn- ident-at?
  "[A-Za-z_$][A-Za-z0-9_$]* over the bytes of `t` from i."
  [t i]
  (let [n (.-length t)]
    (and (< i n)
         (let [c (.charCodeAt t i)] (or (letter? c) (= c 95) (= c 36)))
         (run-of? t (inc i) n (fn [c] (or (letter? c) (digit? c) (= c 95) (= c 36)))))))

(defn- ident? [t] (ident-at? t 0))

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
              (if (and head (not quoted) (and (> (.-length t) 1) (= 46 (.charCodeAt t 0)) (ident-at? t 1)))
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

(def ^:private run-stops
  "The bytes that end a run of token bytes: a newline, `;`, `\"`, a blank, a comma, a bracket."
  #{10 59 34 32 9 13 44 40 91 123 41 93 125})

(defn- run-end [s i n]
  (loop [j i] (if (and (< j n) (not (contains? run-stops (.charCodeAt s j)))) (recur (inc j)) j)))

(defn- string-run-end [s i n]
  (loop [j i] (if (and (< j n) (let [c (.charCodeAt s j)] (not (or (= c 10) (= c 34) (= c 92))))) (recur (inc j)) j)))

(defn- newline-at [s i n]
  (loop [j i] (if (and (< j n) (not= 10 (.charCodeAt s j))) (recur (inc j)) j)))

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

(defn- end-of-line [st]
  (if (:ins st) (update st :sbuf str "\n") (flush-tok st)))

(defn java-scan
  "The Java spellings in the source `src`, one finding a line, in order — vs-wasm-leg java_scan's awk, kind for kind:
   N (an ns form) · F <fqcn> (a class token outside strings) · Q <fqcn> (in a string or a quoted form) · S <C> <m|.|->
   (a simple capitalized token: C/m, C. or C) · M <m> (a `(.m` head; a member of `(. x m)`, `(.. x m …)`, `(memfn m)`)
   · K <word> · I <fqcn> (an import spec) · R <ns> (a lowercase-dotted namespace of ns/name) · D <T> (a deftype /
   defrecord name) · G <f> (one of its fields) · P <x> (instance?'s first operand) · O <slurp|spit|:append|:encoding|lit>
   · B <m> (a method a deftype / defrecord / reify of the file defines). Lines are awk's records: a string's state
   carries across them, an escape and a character literal never do."
  [src]
  (let [n (.-length src)]
    (loop [i 0
           st {:ins false :depth 0 :imp -1 :tok "" :pre "" :head false :sbuf "" :qd -1 :after "" :fd -1 :fw -1
               :ep -1 :bd -1 :bh false :isrc false :mh -1 :mk {} :mc {} :gpkg {} :gq {} :out []}]
      (if (>= i n)
        (:out (flush-tok (if (and (pos? n) (not= 10 (.charCodeAt src (dec n)))) (end-of-line st) st)))
        (let [c (.charCodeAt src i)
              nx (if (< (inc i) n) (.charCodeAt src (inc i)) 10)]
          (cond
            (= c 10) (recur (inc i) (end-of-line st))
            (:ins st)
            (cond
              (= c 92) (if (= nx 10)
                         (recur (inc i) (update st :sbuf str "\\"))
                         (recur (+ i 2) (update st :sbuf str (.slice src i (+ i 2)))))
              (= c 34) (recur (inc i) (assoc st :ins false :sbuf "" :out (emit-str (:sbuf st) (:out st))))
              :else (let [j (string-run-end src i n)] (recur j (update st :sbuf str (.slice src i j)))))
            (and (= c 92) (= "" (:tok st)))
            (let [st (assoc (flush-tok st) :isrc false)
                  st (count-operand st (:depth st))
                  j (if (= nx 10) i (inc i))
                  j (loop [j j] (if (and (< (inc j) n) (alnum? (.charCodeAt src (inc j)))) (recur (inc j)) j))]
              (recur (inc j) (assoc st :pre "" :head false)))
            (= c 59) (recur (newline-at src i n) (flush-tok st))
            (= c 34) (let [st (assoc (flush-tok st) :isrc false :ins true :sbuf "")]
                       (recur (inc i) (count-operand st (:depth st))))
            (or (= c 32) (= c 9) (= c 13) (= c 44)) (recur (inc i) (assoc (flush-tok st) :pre ""))
            (or (= c 40) (= c 91) (= c 123)) (recur (inc i) (open-bracket st (cond (= c 40) "(" (= c 91) "[" :else "{")))
            (or (= c 41) (= c 93) (= c 125)) (recur (inc i) (close-bracket st))
            (and (= "" (:tok st)) (contains? #{39 96 126 64 94} c)) (recur (inc i) (assoc st :pre (.slice src i (inc i))))
            (and (= "" (:tok st)) (= c 35) (contains? #{40 34 123 95 39 63 35} nx))
            (if (= nx 35) (recur (+ i 2) (assoc st :tok "##")) (recur (inc i) st))
            :else (let [j (max (inc i) (run-end src i n))] (recur j (update st :tok str (.slice src i j))))))))))

;; ── cached reads ─────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- text
  "The own bytes of the file `p` (compose.vs own-text; \"\" when it cannot be read), kept in the context's memo: the class trees are read once
   per context, as the bash's greps re-read them per call."
  [ctx p]
  (c/memo ctx [:text p] (fn [] (or (c/own-text ctx p) ""))))

(defn- ident-char? [c] (or (alnum? c) (= c 95) (= c 36)))

(defn- quoted-idents
  "Every identifier the file `p` spells between two double quotes — each \"m\" its text holds, m of [A-Za-z0-9_$]+ —
   as a set, kept in the context's memo. A string spelled \"m\" is a substring of the text exactly when m is in this set:
   such a substring starts right after a quote and its identifier run ends at the next quote, which is what the scan
   reads from every quote."
  [ctx p]
  (c/memo ctx [:quoted-idents p]
          (fn []
           (set (c/own-lines ctx "quoted-v1" p (fn []
            (let [t (text ctx p) n (.-length t)]
              (loop [i 0 out #{}]
                (cond (>= i n) out
                      (not= 34 (.charCodeAt t i)) (recur (inc i) out)
                      ;; from a quote: its identifier run; the char ending the run (a closing quote opens the next)
                      ;; is where the scan goes on
                      :else (let [j (loop [j (inc i)] (if (and (< j n) (ident-char? (.charCodeAt t j))) (recur (inc j)) j))]
                              (recur j (if (and (< j n) (> j (inc i)) (= 34 (.charCodeAt t j)))
                                         (conj out (.slice t (inc i) j))
                                         out))))))))))))

(defn- ident-name?
  "Is `m` an identifier of [A-Za-z0-9_$]+ (the names quoted-idents holds)? A byte loop, not a regex: the callers ask it
   of every wanted name."
  [m]
  (let [n (.-length m)]
    (and (> n 0) (loop [i 0] (cond (>= i n) true (ident-char? (.charCodeAt m i)) (recur (inc i)) :else false)))))

(defn- split-names
  "The names `ms` as [identifiers others], each in `ms`'s order: the split quotes-any? reads, made once per question."
  [ms]
  [(vec (filter ident-name? ms)) (vec (remove ident-name? ms))])

(defn- quotes-others?
  "Does the file `p` spell any of the non-identifier names `others` as \"m\"? Searched in its text."
  [ctx p others]
  (boolean (some (fn [m] (not (neg? (.indexOf (text ctx p) (str "\"" m "\""))))) others)))

(defn- quotes-any?
  "Does the file `p` spell any of the names as \"m\"? `sp` is the names split once (split-names): the memoized set
   answers an identifier; any other name is searched in the text. MEASURED before (K6 run 10, usermanager,
   2026-12-15): compose's java-libs searched every shim file's text once per method name per library — 46 s and 24 s
   of compose's two passes (VS_COMPOSE_TRACE); and (run 15, 2026-12-16, gdb) the identifier test was a regex per
   name per file per library, java-libs' leading frame for minutes."
  [ctx p sp]
  (let [[ids others] sp]
    (or (and (seq ids) (let [qs (quoted-idents ctx p)] (boolean (some (fn [m] (contains? qs m)) ids))))
        (quotes-others? ctx p others))))

(defn- quote-index
  "Each identifier the files quote -> the files quoting it, in `files`' order: built once per context and key (the
   shim trees), so a library's candidates are a lookup per wanted name, not a test per file."
  [ctx k files]
  (c/memo ctx [:quote-index k]
          (fn [] (reduce (fn [m f] (reduce (fn [m id] (assoc m id (conj (get m id []) f))) m (quoted-idents ctx f)))
                         {} files))))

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

(declare java-tables-scan)
(defn- java-tables*
  "java-tables-scan's answer for the tree's analyzer_scope.vs, kept on disk (c/disk-lines, a line a table entry) while
   that file is unchanged. MEASURED before (2026-12-19 3:10 PM ET, gdb samples of THE INCREMENTAL RUN's second launch
   of a two-line program): 2 of 14 samples were this scan's block-lines over analyzer_scope.vs, on every launch"
  [ctx]
  (let [p (str (:vsroot ctx) "/src/vs/analyzer_scope.vs")
        ls (c/own-lines ctx "jtables-v1" p
                         (fn [] (let [{:keys [lang served arms bare]} (java-tables-scan ctx)]
                                  (vec (concat (map (fn [[k v]] (str "L\t" k "\t" v)) lang) (map (fn [m] (str "S\t" m)) served)
                                               (map (fn [m] (str "A\t" m)) arms) (map (fn [[k v]] (str "B\t" k "\t" v)) bare))))))
        rows (map (fn [l] (str/split l #"\t")) ls)
        pick (fn [t] (filter (fn [r] (= (first r) t)) rows))]
    {:lang (into {} (map (fn [r] [(nth r 1) (nth r 2)]) (pick "L")))
     :served (set (map second (pick "S")))
     :arms (set (map second (pick "A")))
     :bare (into {} (map (fn [r] [(nth r 1) (nth r 2)]) (pick "B")))}))

(defn- java-tables-scan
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

(defn jsrc [ctx] (or (c/env ctx "VS_JAVA_SRC") (str (:vsroot ctx) "/src")))

;; THE SCAN CACHE: java-scan's findings of a file kept on disk, keyed by its path and stat signature (fs/stat-sig: device,
;; inode, size, mtime), what else its text depends on (c/read-key) and this scanner's version — a file a compile scans is
;; scanned again only when it changed. Bump scan-version with any change to java-scan. VS_JAVA_SCAN_CACHE=0 turns it off.
;; MEASURED before (2026-12-19, gdb samples of the front composing usermanager, 284 s before the compile's session
;; started): vs.main.java/java-scan in 21 of 60 samples, every Java class file scanned again on every compile
(def ^:private scan-version "java-scan-v2")

(defn- jfile
  "the file `rel` under the Java root, else under a VS_JAVA_ROOTS folder, or nil"
  [ctx rel]
  (some (fn [r] (let [p (str r "/" rel)] (when (c/file? ctx p) p)))
        (let [v (or (c/env ctx "VS_JAVA_ROOTS") "")] (c/memo ctx [:jfile-roots (jsrc ctx) v] (fn [] (vec (cons (jsrc ctx) (fs/colon-fields v))))))))

(defn- own-scan
  "java-scan's findings of `file`'s own text, from THE SCAN CACHE when the file is unchanged."
  [ctx file]
  (c/own-lines ctx scan-version file (fn [] (java-scan (or (c/own-text ctx file) "")))))

(defn scan-lines
  "java-scan's findings of `file` as the compile reads it: those of its own text (own-scan), and those of the default
   core's clause: `N` where the clause is an ns form of its own, `K` for the interop words it refers (java-roots asks only
   whether there is one)."
  [ctx file]
  (let [r (own-scan ctx file)
        {:keys [ns? refers?]} (c/surface-adds ctx file interop-words)
        r (if ns? (into ["N"] r) r)]
    (if refers? (conj r "K surface") r)))

(defn java-roots
  "java_roots: what the Java spellings of the file load, in order — [\"NS\"] when it has an ns form; [\"F\" path] for
   vs.interop, then for each class / namespace the text names [\"L\" class] and [\"F\" its file] when the file exists;
   then [\"M\" method] for each method rule (4) looks up. A method that is a field of a deftype of the file, or a method
   block of its deftype / defrecord / reify, loads nothing."
  [ctx file]
  (let [findings (map (fn [l] (str/split l #" ")) (scan-lines ctx file))]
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
                          (let [p (jfile ctx (str (str/replace x "." "/") ".vs"))]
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

(defn- file-regs "every method name the file registers (regs-of)" [ctx f]
  (c/memo ctx [:regs-of f] (fn [] (c/own-lines ctx "regs-v1" f (fn [] (regs-of (fn [_] true) (text ctx f)))))))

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
  (let [want (set names)
        sp (split-names (vec want))]
    (vec (mapcat (fn [f]
                   (if (not (quotes-any? ctx f sp))
                     []
                     (map (fn [m] [m f]) (filter (fn [m] (contains? want m)) (file-regs ctx f)))))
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

(defn made-classes
  "the classes a source text makes by a literal (make-re), in its order. make-re's words are asked for first: a library's file
   rarely holds one"
  [t]
  (if (some (fn [w] (str/includes? t w)) ["new-object" "construct" "throwable" "throw!" ":vs-type"])
    (vec (for [l (rd/source-lines t) m (re-seq make-re l)] (nth m 2)))
    []))

(defn- file-made "the classes the file makes (made-classes)" [ctx f]
  (c/memo ctx [:java-class-lits f] (fn [] (c/own-lines ctx "lits-v1" f (fn [] (made-classes (text ctx f)))))))

(defn- file-ctors "the classes the file registers with a :ctor; a source without the name registers none" [ctx f]
  (c/memo ctx [:java-ctor-classes f]
          (fn [] (c/own-lines ctx "ctors-v1" f
                              (fn [] (let [s (text ctx f)] (if (neg? (.indexOf s "register-class!")) [] (registered-ctor-classes s))))))))

(defn java-classes
  "java_classes: the classes whose instances the files can make — every `new-object` / `construct` / `throwable` /
   `throw!` / `:vs-type` \"C\" literal, file by file and line by line; then the class of every `(register-class! \"C\"
   …)` that carries a :ctor."
  [ctx files]
  ;; each file's two scans once per context (both callers pour the answer into a set). MEASURED before (2026-12-05,
  ;; usermanager on the default core, ~250 Clojure libraries): compose runs java-libs once per library, and each run
  ;; scanned the Java prelude's sources again, character by character — 30+ min of the front in registered-ctor-classes
  ;; (gdb: compile-cache-key → compose → java-libs → java-classes) before any compile
  (vec (concat (mapcat (fn [f] (file-made ctx f)) files) (mapcat (fn [f] (file-ctors ctx f)) files))))

;; ── java_libs ────────────────────────────────────────────────────────────────────────────────────────────────────────

(declare vs-files-under*)

(defn- vs-files-under
  "Every *.vs file under the directory `d`, recursively (grep -r --include='*.vs'), kept in the context's memo."
  [ctx d]
  (c/memo ctx [:vs-files d] (fn [] (vs-files-under* ctx d))))

(defn- vs-files-under*
  "The walk under `vs-files-under`: each entry's type read from the listing (fs/list-entries), so a directory and a
   file are told apart without a stat; a link or an unknown type is stat'ed as before. MEASURED before (2026-12-19
   4:00 PM ET, THE INCREMENTAL RUN's second launch of a two-line program, VS_COMPOSE_TRACE): java-libs of its one
   library took 1,509 ms, the walks of the Java root's trees (~650 entries, two stats each) among it"
  [ctx d]
  (let [es (fs/list-entries (fs/absolute (:pwd ctx) d))]
    (vec (mapcat (fn [[nm ty]]
                   (let [p (str d "/" nm)]
                     (cond (= ty 3) (vs-files-under* ctx p)
                           (= ty 4) (if (str/ends-with? nm ".vs") [p] [])
                           (c/directory? ctx p) (vs-files-under* ctx p)
                           (and (str/ends-with? nm ".vs") (c/file? ctx p)) [p]
                           :else [])))
                 es))))

(defn- ns-name-line
  "The namespace a file's first `(ns NAME` line names (sed's `s/^[ \\t]*(ns[ \\t]\\{1,\\}\\([^ \\t()]*\\).*/\\1/p`), or nil."
  [src]
  (some (fn [l] (when-let [m (re-find #"^[ \t]*\(ns[ \t]+([^ \t()]*)" l)] (nth m 1))) (rd/source-lines src)))

(defn- file-ns-name [ctx f]
  (c/memo ctx [:ns-name-line f] (fn [] (first (c/own-lines ctx "nsname-v1" f (fn [] (let [n (ns-name-line (text ctx f))] (if n [n] []))))))))

(defn- file-reg-classes "each class the file registers" [ctx f]
  (c/memo ctx [:reg-classes f]
          (fn [] (c/own-lines ctx "regcls-v1" f
                              (fn [] (vec (map (fn [m] (nth m 1))
                                               (mapcat (fn [l] (re-seq #"register-class![ \t\r\f\v]+\"([^\"]+)\"" l)) (rd/source-lines (text ctx f))))))))))

(defn- registers?
  "Does the file `f` register a class (its text holds `register-class!`)? Kept on disk per file (c/disk-lines: its path
   and stat signature), so shim-trees reads a file of the Java root's other trees (edit/, repl/, veil/, … ~110 files,
   none registering) once, not on every launch."
  [ctx f]
  (= ["1"] (c/own-lines ctx "regany-v1" f (fn [] [(if (neg? (.indexOf (text ctx f) "register-class!")) "0" "1")]))))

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
                                      (some (fn [f] (registers? ctx f)) (vs-files-under ctx d))))
                         (fs/glob-dirs (:pwd ctx) root ""))))))

(defn java-libs
  "java_libs: the files THE JAVA PRELUDE compiles in front of the file, each after the libraries it requires, each once
   and never one the artifact carries — the class rules' files, then rule (4)'s registering files of live classes to a
   fixpoint (java.lang.Object's own toString / equals / hashCode / getClass last, and only where nothing loaded
   registers them) — then \"NS\" when the file has an ns form."
  [ctx file]
  (let [root (jsrc ctx)
        ;; a file's roots read its text, the tables and three Java variables, never the stream: kept per file, so compose's
        ;; second pass (a different stream, a new java-libs key) does not scan each library again
        roots (c/memo ctx [:java-roots file (mapv (fn [k] (c/env ctx k)) ["VS_JAVA_QUOTED" "VS_JAVA_SRC" "VS_JAVA_ROOTS"])] (fn [] (java-roots ctx file)))
        ;; a namespace the artifact carries, or THE SERVED STREAM of this compile does (run 0 of its link: THE JAVA
        ;; PRELUDE SERVED) — it links by name, its source never compiled in front
        carried? (fn [ns] (or (c/art-has-ns? ctx ns) (c/eve-stream-has-ns? ctx ns)))
        state (volatile! {:seen #{} :out []})
        seen? (fn [p] (contains? (:seen @state) p))
        add-out (fn [p] (vswap! state (fn [s] (-> s (update :seen conj p) (update :out conj p)))))
        req (fn req [f]
              (doseq [r (c/requires-of ctx f)]
                (let [p (jfile ctx (str (c/ns-rel r) ".vs"))]   ;; a seat's namespaces require vs.seat.classes, beside them
                  (when (and p (not (seen? p)) (not (carried? r)))
                    (vswap! state update :seen conj p)
                    (req p)
                    (vswap! state update :out conj p)))))
        ;; kept per file: compose asks it of each candidate once per library (K6 run 15, 2026-12-16, gdb:
        ;; java-libs -> ns-name-line -> source-lines, the line split byte by byte, per library)
        carried-file? (fn [f] (let [n (file-ns-name ctx f)]
                                (and n (not= n "") (carried? n))))
        add (fn [f]
              (when-not (or (seen? f) (carried-file? f))
                (req f)
                (when-not (seen? f) (add-out f))))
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
                             ;; every class file at every library's java-libs; the identifiers through the trees'
                             ;; quote index (a lookup per name), any other name in each file's text
                             files (vec (mapcat (fn [d] (vs-files-under ctx d)) trees))
                             [ids others] (split-names ms)
                             idx (quote-index ctx trees files)
                             hit (into (set (mapcat (fn [m] (get idx m)) ids))
                                       (when (seq others) (filter (fn [f] (quotes-others? ctx f others)) files)))
                             ;; a file the artifact or the served stream carries is never added (add), so its
                             ;; registrations are not scanned
                             cands (sort (filter (fn [f] (and (not (seen? f)) (contains? hit f) (not (carried-file? f)))) files))
                             regf (vec (sort (distinct (map second (java-regs ctx ms cands)))))]
                         (when (seq regf)
                           ;; each file's registered classes kept per file, as its ns name (one scan per context)
                           (let [fcls (into {} (map (fn [f] [f (file-reg-classes ctx f)])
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
                          (rd/scan (map (fn [f] (or (c/read-source ctx f) "")) cf)))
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

;; ── THE FACTORY'S SCANS (vs.main.compose) ─────────────────────────────────────────────────────────────────────────────

(defn write-factory-scans!
  "Every scan of a source's own text, asked of those a program reaches (the served ones, cohost's own among them, and those
   under src/) and of the default core's file, and the Java tables of analyzer_scope.vs, written into the file `to`: how many
   sources it holds. Of the factory's run (VS_LINK_CORE=1); a context of another run notes nothing. MEASURED before
   (2026-12-27, an engine pack's install, two lines that print): 43 s of the first launch were these scans"
  [ctx to]
  (let [src (str (:vsroot ctx) "/src")
        ;; what a program outside this tree reaches: the Java layer, Clojure's namespaces, the host's
        under (concat (mapcat (fn [d] (vs-files-under ctx (str src "/" d))) ["java" "javax" "clojure" "vs/base" "vs/cljs" "vs/host"])
                      [(str src "/vs/cap.vs") (str src "/vs/host.vs")])
        core (str (:vsroot ctx) "/vendor/cohost-core/src/cohost/core.vs")
        tables (str src "/vs/analyzer_scope.vs")
        files (vec (sort (distinct (filter (fn [p] (c/file? ctx p)) (concat (c/served-closure ctx) under [core])))))
        al (c/js-aliases ctx)]
    (c/core-surface-names ctx)
    (when (c/file? ctx tables) (java-tables ctx))
    (doseq [f files]
      (doseq [scan [scan-lines file-made file-ctors file-regs file-ns-name file-reg-classes quoted-idents registers? c/ns-requires c/file-modules (fn [ctx f] (c/file-aliases ctx al f))]] (scan ctx f)))
    (c/write-factory-notes! ctx (distinct (conj files core tables)) to)))
