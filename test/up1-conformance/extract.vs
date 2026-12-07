;; extract.vs - UP1 conformance: corpus rows -> one generated .vs program per case + manifest.tsv.
;;
;; test/up1-conformance/run compiles this once and runs it under wasmtime with a work directory preopened at `/`:
;;   in   corpus.edn        the vendored corpus (copied verbatim), or selftest.edn for the harness self-test
;;        exclusions.edn    vendor/jolt-conformance-overlay/corpus.edn.d/exclusions.edn (or [] when absent)
;;        smoke.edn         the smoke subset: a vector of [suite label]
;;        profile.edn       upstream's feature profile (vendor/jolt-conformance/test-conformance/profile.edn)
;;        case-helpers.vs   the verdict helpers placed at the top of every case
;;   out  cases/<id>.vs     one program per runnable :common row
;;        cases/<id>.exp.vs its attribution probe (value rows): the :expected form alone
;;        manifest.tsv      one line per corpus row: id disp smoke expect hoisted want suite label features [why]
;;        stdout            `UP1-EXTRACT ...` (the tally) or `UP1-EXTRACT-ERROR ...` (refused; nothing usable)
;;
;; The corpus is read with VS's own reader, but a case's SOURCE is never re-printed from read data: printing
;; would drop metadata, rewrite #() and syntax-quote, and renormalize literals. The :actual string is split at
;; its top-level forms by a text scanner (strings, chars, comments, #_ and every dispatch macro aware) into RAW
;; SPANS — each form with the whitespace, comments and #_ discards before it — so the reader VS compiles with sees
;; every byte of the row. A top-level (do ...) is hoisted into its forms, the way Clojure's compiler treats a
;; top-level do, ONLY when it holds a top-level-sensitive form (def*, ns, require, extend*, …): hoisting a plain do
;; would hand VS the row's answer without its do (a do-subject row passing on a do VS never saw). Every span but
;; the last is emitted as its own top-level form; the last is the case's value form, realized deep inside the
;; same try (user/up1-force — the oracle's force-deep, certify.clj), so a raise while realizing is a raise.

(ns up1.extract (:require [clojure.string :as str]))

;; -- the text scanner (byte-indexed: VS strings are UTF-8, and every delimiter it splits at is ASCII) --------

(def ws-chars #{" " "\n" "\t" "\r" ","})
;; LispReader's terminating macro characters: a token (symbol, number, keyword, char name) ends at one
(def term-chars #{"\"" ";" "@" "^" "`" "~" "(" ")" "[" "]" "{" "}" "\\"})
(def close-chars #{")" "]" "}"})

(defn ch [s i] (if (< i (count s)) (subs s i (inc i)) nil))

(defn scan-fail [what i] (throw (ex-info (str "scan: " what " at byte " i) {:up1/scan i})))

(declare read-form)

(defn skip-line [s i]
  (loop [i i]
    (let [c (ch s i)]
      (if (or (nil? c) (= c "\n")) i (recur (inc i))))))

;; whitespace, commas, ; and #! comments, and #_ discards (the discarded form is consumed)
(defn skip-ws [s i]
  (loop [i i]
    (let [c (ch s i)]
      (cond
        (nil? c) i
        (contains? ws-chars c) (recur (inc i))
        (= c ";") (recur (skip-line s i))
        (and (= c "#") (= (ch s (inc i)) "_")) (recur (read-form s (skip-ws s (+ i 2))))
        (and (= c "#") (= (ch s (inc i)) "!")) (recur (skip-line s i))
        :else i))))

(defn read-string-lit [s i]
  (loop [i i]
    (let [c (ch s i)]
      (cond
        (nil? c) (scan-fail "unterminated string" i)
        (= c "\\") (recur (+ i 2))
        (= c "\"") (inc i)
        :else (recur (inc i))))))

(defn read-token [s i]
  (loop [i i]
    (let [c (ch s i)]
      (if (or (nil? c) (contains? ws-chars c) (contains? term-chars c)) i (recur (inc i))))))

(defn read-delim [s i close]
  (loop [i (skip-ws s i)]
    (let [c (ch s i)]
      (cond
        (nil? c) (scan-fail (str "unbalanced, expected " close) i)
        (= c close) (inc i)
        (contains? close-chars c) (scan-fail (str "mismatched " c) i)
        :else (recur (skip-ws s (read-form s i)))))))

;; i is at the first byte of a form; answers the index just past it
(defn read-form [s i]
  (let [c (ch s i) d (ch s (inc i))]
    (cond
      (nil? c) (scan-fail "end of input inside a form" i)
      (= c "(") (read-delim s (inc i) ")")
      (= c "[") (read-delim s (inc i) "]")
      (= c "{") (read-delim s (inc i) "}")
      (contains? close-chars c) (scan-fail (str "unexpected " c) i)
      (= c "\"") (read-string-lit s (inc i))
      ;; a char literal: the byte after the backslash is always taken (\( \" \\ \space), then token bytes
      (= c "\\") (if (nil? d) (scan-fail "dangling backslash" i) (read-token s (+ i 2)))
      (or (= c "'") (= c "`") (= c "@")) (read-form s (skip-ws s (inc i)))
      (= c "~") (read-form s (skip-ws s (if (= d "@") (+ i 2) (inc i))))
      (= c "^") (read-form s (skip-ws s (read-form s (skip-ws s (inc i)))))
      (= c "#")
      (cond
        (= d "(") (read-delim s (+ i 2) ")")
        (= d "{") (read-delim s (+ i 2) "}")
        (= d "\"") (read-string-lit s (+ i 2))
        (= d "'") (read-form s (skip-ws s (+ i 2)))
        (= d "=") (read-form s (skip-ws s (+ i 2)))
        (= d "^") (read-form s (skip-ws s (read-form s (skip-ws s (+ i 2)))))
        (= d "?") (read-form s (skip-ws s (if (= (ch s (+ i 2)) "@") (+ i 3) (+ i 2))))
        (= d "#") (read-token s (+ i 2))
        (= d ":") (read-form s (skip-ws s (read-token s (+ i 2))))
        :else (read-form s (skip-ws s (read-token s (inc i)))))
      :else (read-token s i))))

(defn top-forms [s]
  (let [n (count s)]
    (loop [i (skip-ws s 0) acc []]
      (if (>= i n)
        acc
        (let [j (read-form s i)]
          (if (> j n) (scan-fail "form runs past the end" n) nil)
          (recur (skip-ws s j) (conj acc (subs s i j))))))))

;; the raw spans: {:form <the form's bytes> :text <the bytes from the previous form's end to this one's end>};
;; whatever follows the last form (a trailing comment or #_ discard) rides on the last span
(defn top-spans [s]
  (let [n (count s)]
    (loop [p 0 i (skip-ws s 0) acc []]
      (if (>= i n)
        (if (and (seq acc) (< p n))
          (conj (pop acc) (assoc (peek acc) :text (str (:text (peek acc)) (subs s p n))))
          acc)
        (let [j (read-form s i)]
          (if (> j n) (scan-fail "form runs past the end" n) nil)
          (recur j (skip-ws s j) (conj acc {:form (subs s i j) :text (subs s p j)})))))))

;; the head token of a list form's bytes ("do", "defn", "clojure.core/defn"), or nil
(defn form-head [f]
  (if (str/starts-with? f "(")
    (let [i (skip-ws f 1) j (read-token f i)] (if (> j i) (subs f i j) nil))
    nil))

(defn do-body [f] (subs f 3 (dec (count f))))

;; forms whose meaning depends on being compiled and run before the forms after them, as Clojure's top level does
(def sensitive-heads #{"ns" "in-ns" "require" "use" "import" "refer" "refer-clojure" "alias" "declare"
                       "extend" "extend-type" "extend-protocol" "load" "load-file"})
(defn sensitive? [f]
  (let [h (form-head f)]
    (cond
      (nil? h) false
      (= h "do") (if (some (fn [sp] (sensitive? (:form sp))) (top-spans (do-body f))) true false)
      (str/starts-with? h "def") true
      :else (contains? sensitive-heads h))))

;; the row's spans, a top-level (do ...) holding a sensitive form hoisted into its own, recursively
(defn hoist [s]
  (vec (mapcat (fn [sp] (if (and (= "do" (form-head (:form sp))) (sensitive? (:form sp)))
                          (hoist (do-body (:form sp)))
                          [(:text sp)]))
               (top-spans s))))

;; -- the case program ------------------------------------------------------------------------------------

(def helpers (slurp "case-helpers.vs"))

(defn case-program [id forms expected]
  (let [pre (if (empty? forms) [] (pop forms))
        value (if (empty? forms) "nil" (peek forms))]
    (str ";; UP1 conformance case " id " - generated by test/up1-conformance/extract.vs (see manifest.tsv); do not edit.\n"
         helpers "\n"
         (apply str (map (fn [f] (str f "\n")) pre))
         "(def up1-a (try [:ok (user/up1-force " value "\n)] (catch :default up1-x [:threw up1-x])))\n"
         (if (= :throws expected)
           "(def up1-e [:throws])\n"
           (str "(def up1-e (try [:ok " expected "\n] (catch :default up1-x [:threw up1-x])))\n"))
         "(user/up1-report up1-a up1-e)\n")))

;; the attribution probe: the :expected form alone, compiled by the driver only when a case's compile fails,
;; to tell a failure in :actual from one in :expected
(defn expected-program [id expected]
  (str ";; UP1 conformance case " id " - attribution probe (:expected alone); do not edit.\n"
       "(def up1-e (try [:ok " expected "\n] (catch :default up1-x [:threw up1-x])))\n"))

;; -- the overlay --------------------------------------------------------------------------------------------

(def overlay (vec (read-string (slurp "exclusions.edn"))))

(defn overlay-problem [o]
  (cond
    (not (map? o)) "an entry is not a map"
    (not (string? (:label o))) "an entry has no :label string"
    (not (contains? #{:excluded :re-expect} (:status o))) (str "bad :status for " (pr-str (:label o)))
    (or (not (string? (:reason o))) (str/blank? (:reason o))) (str "no :reason for " (pr-str (:label o)))
    (and (= :re-expect (:status o)) (not (or (= :throws (:expected o)) (string? (:expected o)))))
    (str ":re-expect needs :expected (a source string or :throws) for " (pr-str (:label o)))
    :else nil))

(defn overlay-matches? [o row]
  (and (= (:label o) (:label row))
       (or (nil? (:suite o)) (= (:suite o) (:suite row)))))

;; -- the walk ---------------------------------------------------------------------------------------------

(def rows (vec (read-string (slurp "corpus.edn"))))
;; keyed on a joined string, not the [suite label] vector: a set of vectors whose strings came from read-string
;; answers contains? false for an equal vector of other strings (a VS hashing defect, reported by UP1)
(defn case-key [suite label] (str suite " :: " label))
(def smoke (set (map (fn [p] (case-key (first p) (second p))) (read-string (slurp "smoke.edn")))))
;; upstream's feature profile (test-conformance/profile.edn, generated by its certifier against JVM Clojure): the
;; rows it lists are NON-portable, with the host feature each needs. A :common row it lists still runs; the
;; manifest and the results carry its features so a red on a jolt-dialect row is counted apart, never hidden.
(def profile
  (into {} (map (fn [e] [(case-key (:suite e) (:label e)) (str/join "," (map name (:features e)))])
                (:entries (read-string (slurp "profile.edn"))))))

(defn row-id [i] (str "c" (subs (str (+ 10000 i)) 1)))

(defn one-line [s] (str/replace (str/replace (str s) "\t" " ") "\n" " "))

;; the disposition of one row, and its program when it runs
(defn plan-row [i row]
  (let [id (row-id i)
        hits (filter (fn [o] (overlay-matches? o row)) overlay)
        o (first hits)
        expected (if (and o (= :re-expect (:status o))) (:expected o) (:expected row))
        base {:id id :row row :smoke (contains? smoke (case-key (:suite row) (:label row))) :overlay o
              :features (get profile (case-key (:suite row) (:label row)))
              :expect (if (= :throws expected) "throws" "value")}]
    (cond
      (not= :common (:portability row))
      (assoc base :disp (if (nil? (:portability row)) "skip:no-portability" "skip:jvm"))
      (and o (= :excluded (:status o))) (assoc base :disp "skip:overlay-excluded")
      :else
      (let [split (try [:ok (hoist (:actual row))] (catch :default x [:scan (ex-message x)]))
            exp (if (= :throws expected)
                  [:ok nil]
                  (try (let [fs (top-forms expected)]
                         (if (= 1 (count fs)) [:ok nil] [:bad (str (count fs) " forms in :expected")]))
                       (catch :default x [:bad (ex-message x)])))]
        (cond
          (= :scan (first split)) (assoc base :disp "harness:unscannable-actual" :why (second split))
          (= :bad (first exp)) (assoc base :disp "harness:unscannable-expected" :why (second exp))
          :else (assoc base
                       :disp (if (and o (= :re-expect (:status o))) "run:re-expect" "run")
                       :hoisted (dec (max 1 (count (second split))))
                       :program (case-program id (second split) expected)
                       :exp-program (if (= :throws expected) nil (expected-program id expected))))))))

(defn manifest-line [p]
  (str (:id p) "\t" (:disp p) "\t" (if (:smoke p) "smoke" "-") "\t" (:expect p) "\t"
       (if (:hoisted p) (:hoisted p) "-") "\t" (or (get (:row p) :up1/want) "-") "\t"
       (one-line (:suite (:row p))) "\t" (one-line (:label (:row p))) "\t" (or (:features p) "-")
       (if (:why p) (str "\t" (one-line (:why p))) "")
       "\n"))

(def problems (vec (remove nil? (map overlay-problem overlay))))
(def stale (vec (filter (fn [o] (and (map? o) (not (some (fn [r] (overlay-matches? o r)) rows)))) overlay)))
(def ambiguous (vec (filter (fn [o] (and (map? o) (nil? (:suite o))
                                         (< 1 (count (filter (fn [r] (overlay-matches? o r)) rows)))))
                            overlay)))

(if (or (seq problems) (seq stale) (seq ambiguous))
  (do
    (doseq [p problems] (println (str "UP1-EXTRACT-ERROR overlay: " p)))
    (doseq [o stale] (println (str "UP1-EXTRACT-ERROR overlay: stale (matches no corpus row): " (pr-str (:label o)))))
    (doseq [o ambiguous] (println (str "UP1-EXTRACT-ERROR overlay: ambiguous label (add :suite): " (pr-str (:label o))))))
  (let [plans (vec (map-indexed plan-row rows))
        runs (filter :program plans)]
    (doseq [p runs]
      (spit (str "cases/" (:id p) ".vs") (:program p))
      (if (:exp-program p) (spit (str "cases/" (:id p) ".exp.vs") (:exp-program p)) nil))
    (spit "manifest.tsv" (apply str (map manifest-line plans)))
    (let [tally (frequencies (map :disp plans))]
      (println (str "UP1-EXTRACT rows=" (count plans)
                    " common=" (count (filter (fn [p] (= :common (:portability (:row p)))) plans))
                    " written=" (count runs)
                    " smoke=" (count (filter (fn [p] (and (:smoke p) (:program p))) plans))
                    " smoke-listed=" (count smoke)
                    " profiled-common=" (count (filter (fn [p] (and (:features p) (:program p))) plans))
                    (apply str (map (fn [k] (str " " k "=" (get tally k))) (sort (keys tally)))))))))
