;; vsfmt_compiled_test.vs — vs.vsfmt, the canonical formatter, on the compiled path (vs src Phase 0).
;;
;; The formatter (vs/src/vs/vsfmt.vs) runs compiled with no host interop and its output must not change.
;; Every expected string below is the BASE (3c0c9d390) formatter's own output, read off the unmodified source
;; run on its JS host (ClojureScript, nbb) — the oracle the work's whole-corpus parity was proven against
;; (359 .vs files under vs/src + vs/test/src-editing and its 102 coal-mine .cljc fixtures: 461). The formatted fixtures
;; live beside the inputs in vs/test/src-editing/formatted/ (*.fmt: the suite does not compile them).
(ns vsfmt-compiled-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.cst :as cst]
            [vs.vsfmt :as fmt]))

(defn fixture [rel]
  (try (slurp (str "vs/test/src-editing/" rel))
       (catch Exception e (slurp (str "test/src-editing/" rel)))))

;; [name source format-string format-node-of-the-parsed-root]. The last is nil where standalone format-node is
;; skipped: it runs unmemoised, as the JS twin's did, so a call nested 16 deep ("deep": 1,441,792 format-node
;; calls standalone, 1,017 under format-string) outgrows the 2 GiB slab; format-string checks it.
(def cases
  [["l10-empty-binding-multiline"
    "(defn f [x]\n  (let [] (+ x 1)))\n"
    "(defn f [x]\n  (let []\n    (+ x 1)))\n"
    "(defn f [x]\n  (let []\n    (+ x 1)))"]
   ["empty-binding-single"
    "(let [] x)\n"
    "(let []\n  x)\n"
    "(let []\n  x)"]
   ["empty-colls"
    "(def e [[] {} #{} () \"\"])\n"
    "(def e [[] {} #{} () \"\"])\n"
    "(def e [[] {} #{} () \"\"])"]
   ["let-pairs"
    "(let [a 1\n b 2] (+ a b))\n"
    "(let [a 1\n      b 2]\n  (+ a b))\n"
    "(let [a 1\n      b 2]\n  (+ a b))"]
   ["let-pairs-long"
    "(let [alpha-value (compute-something-long :with-option 1) beta-value (another-call alpha-value :x 2) gamma (+ alpha-value beta-value)] (println alpha-value beta-value gamma))\n"
    "(let [alpha-value (compute-something-long :with-option 1)\n      beta-value (another-call alpha-value :x 2)\n      gamma (+ alpha-value beta-value)]\n  (println alpha-value beta-value gamma))\n"
    "(let [alpha-value (compute-something-long :with-option 1)\n      beta-value (another-call alpha-value :x 2)\n      gamma (+ alpha-value beta-value)]\n  (println alpha-value beta-value gamma))"]
   ["cond-pairs"
    "(cond (< x 0) :negative-number-here (= x 0) :zero-value-here (> x 100) :very-large-number :else :some-positive-number)\n"
    "(cond\n  (< x 0) :negative-number-here\n  (= x 0) :zero-value-here\n  (> x 100) :very-large-number\n  :else :some-positive-number)\n"
    "(cond\n  (< x 0) :negative-number-here\n  (= x 0) :zero-value-here\n  (> x 100) :very-large-number\n  :else :some-positive-number)"]
   ["threading"
    "(-> request (assoc :status 200) (assoc-in [:headers \"Content-Type\"] \"text/html\") (update :body str) (dissoc :internal))\n"
    "(-> request\n    (assoc :status 200)\n    (assoc-in [:headers \"Content-Type\"] \"text/html\")\n    (update :body str)\n    (dissoc :internal))\n"
    "(-> request\n    (assoc :status 200)\n    (assoc-in [:headers \"Content-Type\"] \"text/html\")\n    (update :body str)\n    (dissoc :internal))"]
   ["map-comments"
    "{:a 1 ;; one\n :b 2\n ;; before c\n :c 3}\n"
    "{:a 1  ;; one\n :b 2\n ;; before c\n :c 3}\n"
    "{:a 1  ;; one\n :b 2\n ;; before c\n :c 3}"]
   ["map-long"
    "{:host \"localhost\" :port 8080 :debug true :tags #{:web :api} :name \"a long service name here\"}\n"
    "{:host \"localhost\"\n :port 8080\n :debug true\n :tags #{:web :api}\n :name \"a long service name here\"}\n"
    "{:host \"localhost\"\n :port 8080\n :debug true\n :tags #{:web :api}\n :name \"a long service name here\"}"]
   ["reader-cond"
    "#?(:clj (foo) :cljs (bar))\n"
    "#?(:clj (foo) :cljs (bar))\n"
    "#?(:clj (foo) :cljs (bar))"]
   ["reader-cond-long"
    "#?(:clj (java.util.UUID/randomUUID) :cljs (random-uuid) :default (throw (ex-info \"unsupported platform here\" {})))\n"
    "#?(:clj (java.util.UUID/randomUUID)\n   :cljs (random-uuid)\n   :default (throw (ex-info \"unsupported platform here\" {})))\n"
    "#?(:clj (java.util.UUID/randomUUID)\n   :cljs (random-uuid)\n   :default (throw (ex-info \"unsupported platform here\" {})))"]
   ["trailing-comment"
    "(def a 1) ;; trailing\n(def b 2)\n;; header\n(def c 3)\n"
    "(def a 1) ;; trailing\n(def b 2)\n;; header\n(def c 3)\n"
    "(def a 1) ;; trailing\n(def b 2)\n;; header\n(def c 3)"]
   ["end-comments"
    "(defn g [x]\n  (inc x)\n  ;; end comment\n  )\n"
    "(defn g [x]\n  (inc x)\n  ;; end comment\n)\n"
    "(defn g [x]\n  (inc x)\n  ;; end comment\n)"]
   ["blank-runs"
    "(a)\n\n\n\n(b)\n\n\n(c)\n(d)"
    "(a)\n\n(b)\n\n(c)\n(d)\n"
    "(a)\n\n(b)\n\n(c)\n(d)"]
   ["no-trailing-newline"
    "(a)"
    "(a)\n"
    "(a)"]
   ["only-comment"
    ";; just a comment"
    ";; just a comment\n"
    ";; just a comment\n"]
   ["empty"
    ""
    "\n"
    ""]
   ["crlf"
    "(a 1)\r\n(b 2)\r\n"
    "(a 1)\n(b 2)\n"
    "(a 1)\n(b 2)"]
   ["ns-require"
    "(ns demo.core (:require [clojure.string :as str] [vs.cst :as cst]) (:import (java.util Date)))\n"
    "(ns demo.core\n  (:require\n   [clojure.string :as str]\n   [vs.cst :as cst])\n  (:import (java.util Date)))\n"
    "(ns demo.core\n  (:require\n   [clojure.string :as str]\n   [vs.cst :as cst])\n  (:import (java.util Date)))"]
   ["dispatch-forms"
    "(f #{1 2} #(inc %) @a 'q `(~x ~@y) #_skip #\"re\\\"x\" #'v ^:private z ^{:a 1} w #inst \"2020\" ##Inf ##-Inf ##NaN \\a \\space \\é)\n"
    "(f #{1 2} #(inc %) @a 'q `(~x ~@y) #_skip #\"re\\\"x\" #'v ^:private z ^{:a 1} w\n   #inst \"2020\" ##Inf ##-Inf ##NaN \\a \\space \\é)\n"
    "(f #{1 2} #(inc %) @a 'q `(~x ~@y) #_skip #\"re\\\"x\" #'v ^:private z ^{:a 1} w\n   #inst \"2020\" ##Inf ##-Inf ##NaN \\a \\space \\é)"]
   ["strings-escapes"
    "(def s \"a\\nb\\t\\\"q\\\" \\u00e9\")\n(def m \"line1\nline2\")\n"
    "(def s \"a\\nb\\t\\\"q\\\" \\u00e9\")\n(def m\n  \"line1\nline2\")\n"
    "(def s \"a\\nb\\t\\\"q\\\" \\u00e9\")\n(def m\n  \"line1\nline2\")"]
   ["deftypes"
    "(deftype Point [x y] Object (toString [_] (str x \",\" y)))\n(defrecord R [a b])\n(defprotocol P (m1 [this]) (m2 [this a]))\n(defmethod area :circle [{:keys [r]}] (* Math/PI r r))\n(reify P (m1 [_] 1) (m2 [_ a] a))\n"
    "(deftype Point [x y]\n  Object\n  (toString [_] (str x \",\" y)))\n(defrecord R [a b])\n(defprotocol P\n  (m1 [this])\n  (m2 [this a]))\n(defmethod area :circle\n  [{:keys [r]}]\n  (* Math/PI r r))\n(reify P\n  (m1 [_] 1)\n  (m2 [_ a] a))\n"
    "(deftype Point [x y]\n  Object\n  (toString [_] (str x \",\" y)))\n(defrecord R [a b])\n(defprotocol P\n  (m1 [this])\n  (m2 [this a]))\n(defmethod area :circle\n  [{:keys [r]}]\n  (* Math/PI r r))\n(reify P\n  (m1 [_] 1)\n  (m2 [_ a] a))"]
   ["multi-arity"
    "(defn h ([] (h 1)) ([a] (h a 2)) ([a b] (+ a b)))\n"
    "(defn h\n  ([] (h 1))\n  ([a] (h a 2))\n  ([a b] (+ a b)))\n"
    "(defn h\n  ([] (h 1))\n  ([a] (h a 2))\n  ([a b] (+ a b)))"]
   ["docstring"
    "(defn k \"Docstring here.\" [a b] (+ a b))\n"
    "(defn k\n  \"Docstring here.\"\n  [a b]\n  (+ a b))\n"
    "(defn k\n  \"Docstring here.\"\n  [a b]\n  (+ a b))"]
   ["meta-params"
    "(defn ^String nm ^String [^long x] (str x))\n"
    "(defn ^String nm ^String [^long x]\n  (str x))\n"
    "(defn ^String nm ^String [^long x]\n  (str x))"]
   ["width-ascii-fits"
    "(foo \"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\" \"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\" bar)\n"
    "(foo \"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\" \"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\" bar)\n"
    "(foo \"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\" \"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\" bar)"]
   ["width-e-acute"
    "(foo \"éééééééééééééééééééééééééééééé\" \"éééééééééééééééééééééééééééééé\" bar)\n"
    "(foo \"éééééééééééééééééééééééééééééé\" \"éééééééééééééééééééééééééééééé\" bar)\n"
    "(foo \"éééééééééééééééééééééééééééééé\" \"éééééééééééééééééééééééééééééé\" bar)"]
   ["width-emdash"
    "(foo-bar \"———————————————————————————————————\" \"————————————————————————————\")\n"
    "(foo-bar \"———————————————————————————————————\" \"————————————————————————————\")\n"
    "(foo-bar \"———————————————————————————————————\" \"————————————————————————————\")"]
   ["width-astral-breaks"
    "(foo \"😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀\" \"😀😀😀😀😀😀😀😀😀😀\" baz-quux)\n"
    "(foo \"😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀\" \"😀😀😀😀😀😀😀😀😀😀\"\n     baz-quux)\n"
    "(foo \"😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀\" \"😀😀😀😀😀😀😀😀😀😀\"\n     baz-quux)"]
   ["width-astral-fits"
    "(foo \"😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀\" \"😀😀😀😀😀😀😀😀😀😀\" b)\n"
    "(foo \"😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀\" \"😀😀😀😀😀😀😀😀😀😀\" b)\n"
    "(foo \"😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀\" \"😀😀😀😀😀😀😀😀😀😀\" b)"]
   ["width-mixed-indent"
    "(defn wide []\n  (let [x \"éééééééééééééééééééé————————————————————\"] (str x \"😀😀😀😀😀\")))\n"
    "(defn wide []\n  (let [x \"éééééééééééééééééééé————————————————————\"]\n    (str x \"😀😀😀😀😀\")))\n"
    "(defn wide []\n  (let [x \"éééééééééééééééééééé————————————————————\"]\n    (str x \"😀😀😀😀😀\")))"]
   ["comment-unicode"
    "(def a 1) ;; café — 😀\n;; header —\n(def b \"é\")\n"
    "(def a 1) ;; café — 😀\n;; header —\n(def b \"é\")\n"
    "(def a 1) ;; café — 😀\n;; header —\n(def b \"é\")"]
   ["deep"
    "(a (b (c (d (e (f (g (h (i (j (k (l (m (n (o (p 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20)))))))))))))))\n"
    "(a (b (c (d (e (f (g (h (i (j (k (l (m (n (o (p 1 2 3 4 5 6 7 8 9 10 11 12 13 14\n                                                15 16 17 18 19 20)))))))))))))))\n"
    nil]
   ["call-hanging"
    "(some-function-name argument-one argument-two argument-three argument-four argument-five)\n"
    "(some-function-name argument-one argument-two argument-three argument-four\n                    argument-five)\n"
    "(some-function-name argument-one argument-two argument-three argument-four\n                    argument-five)"]
   ["call-comments"
    "(foo a ;; about a\n b\n ;; before c\n c)\n"
    "(foo a  ;; about a\n     b\n     ;; before c\n     c)\n"
    "(foo a  ;; about a\n     b\n     ;; before c\n     c)"]
   ["vector-long"
    "[:alpha :beta :gamma :delta :epsilon :zeta :eta :theta :iota :kappa :lambda :mu :nu :xi]\n"
    "[:alpha\n :beta\n :gamma\n :delta\n :epsilon\n :zeta\n :eta\n :theta\n :iota\n :kappa\n :lambda\n :mu\n :nu\n :xi]\n"
    "[:alpha\n :beta\n :gamma\n :delta\n :epsilon\n :zeta\n :eta\n :theta\n :iota\n :kappa\n :lambda\n :mu\n :nu\n :xi]"]
   ["set-long"
    "#{:alpha :beta :gamma :delta :epsilon :zeta :eta :theta :iota :kappa :lambda :mu :nu :xi}\n"
    "#{:alpha\n  :beta\n  :gamma\n  :delta\n  :epsilon\n  :zeta\n  :eta\n  :theta\n  :iota\n  :kappa\n  :lambda\n  :mu\n  :nu\n  :xi}\n"
    "#{:alpha\n  :beta\n  :gamma\n  :delta\n  :epsilon\n  :zeta\n  :eta\n  :theta\n  :iota\n  :kappa\n  :lambda\n  :mu\n  :nu\n  :xi}"]
   ["arity-body"
    "(fn ([a] a) ([a b] (+ a b (* a b) (- a b) (quot a b) (rem a b) (mod a b) (max a b))))\n"
    "(fn ([a] a)\n  ([a b] (+ a b (* a b) (- a b) (quot a b) (rem a b) (mod a b) (max a b))))\n"
    "(fn ([a] a)\n  ([a b] (+ a b (* a b) (- a b) (quot a b) (rem a b) (mod a b) (max a b))))"]
   ["method-sig"
    "(extend-type Foo IBar (bar [this x] (do-something this x) (and-more x)))\n"
    "(extend-type Foo\n  IBar\n  (bar [this x] (do-something this x) (and-more x)))\n"
    "(extend-type Foo\n  IBar\n  (bar [this x] (do-something this x) (and-more x)))"]
   ["case-pairs"
    "(case op :add (+ a b) :sub (- a b) :mul (* a b) :div (/ a b) (throw (ex-info \"bad op\" {:op op})))\n"
    "(case op\n  :add (+ a b)\n  :sub (- a b)\n  :mul (* a b)\n  :div (/ a b)\n  (throw (ex-info \"bad op\" {:op op})))\n"
    "(case op\n  :add (+ a b)\n  :sub (- a b)\n  :mul (* a b)\n  :div (/ a b)\n  (throw (ex-info \"bad op\" {:op op})))"]
   ["condp"
    "(condp = x 1 \"one\" 2 \"two\" 3 \"three\" 4 \"four\" 5 \"five\" \"many\")\n"
    "(condp = x\n  1 \"one\"\n  2 \"two\"\n  3 \"three\"\n  4 \"four\"\n  5 \"five\"\n  \"many\")\n"
    "(condp = x\n  1 \"one\"\n  2 \"two\"\n  3 \"three\"\n  4 \"four\"\n  5 \"five\"\n  \"many\")"]
   ["unbalanced"
    "(defn broken [x]\n  (let [y 1]\n"
    "(defn broken [x]\n  (let [y 1]\n"
    "(defn broken [x]\n  (let [y 1]"]
   ["stray-closer"
    "(a))\n]\n(b)\n"
    "(a)\n)\n]\n(b)\n"
    "(a)\n)\n]\n(b)"]
   ["ns-map"
    "(def m #:person{:name \"x\" :age 1})\n"
    "(def m #:person{:name \"x\" :age 1})\n"
    "(def m #:person{:name \"x\" :age 1})"]
   ["tagged"
    "(def t #my/tag [1 2 3])\n"
    "(def t #my/tag [1 2 3])\n"
    "(def t #my/tag [1 2 3])"]
   ["comma"
    "(f a, b, c)\n{:a 1, :b 2}\n"
    "(f a b c)\n{:a 1 :b 2}\n"
    "(f a b c)\n{:a 1 :b 2}"]
   ["when-single"
    "(when x (y))\n"
    "(when x (y))\n"
    "(when x (y))"]
   ["if-long"
    "(if (and (some-predicate? x) (another-predicate? y)) (do-the-thing x y) (do-the-other-thing y x))\n"
    "(if (and (some-predicate? x) (another-predicate? y))\n  (do-the-thing x y)\n  (do-the-other-thing y x))\n"
    "(if (and (some-predicate? x) (another-predicate? y))\n  (do-the-thing x y)\n  (do-the-other-thing y x))"]
   ["def-long"
    "(def some-long-name (some-function-call-with-arguments :a 1 :b 2 :c 3 :d 4 :e 5 :f 6))\n"
    "(def some-long-name\n  (some-function-call-with-arguments :a 1 :b 2 :c 3 :d 4 :e 5 :f 6))\n"
    "(def some-long-name\n  (some-function-call-with-arguments :a 1 :b 2 :c 3 :d 4 :e 5 :f 6))"]
   ["try-catch"
    "(try (risky) (catch Exception e (log e) nil) (finally (cleanup)))\n"
    "(try\n  (risky)\n  (catch Exception e (log e) nil)\n  (finally (cleanup)))\n"
    "(try\n  (risky)\n  (catch Exception e (log e) nil)\n  (finally (cleanup)))"]
   ["loop-empty-binding"
    "(loop [] (when (more?) (step!) (recur)))"
    "(loop []\n  (when (more?) (step!) (recur)))\n"
    "(loop []\n  (when (more?) (step!) (recur)))"]
   ["l10-no-newline"
    "(defn f [x]\n  (let [] (+ x 1)))"
    "(defn f [x]\n  (let []\n    (+ x 1)))\n"
    "(defn f [x]\n  (let []\n    (+ x 1)))"]])

(deftest snippets-format-as-the-base-formatter-did
  (doseq [[nm src expected node-expected] cases]
    (is (= expected (fmt/format-string src)) nm)
    (if (nil? node-expected)
      nil
      (is (= node-expected (cst/cst-to-string (fmt/format-node (cst/parse src)))) (str nm " (format-node)")))
    (is (= expected (fmt/format-string expected)) (str nm " (idempotent)"))))

(deftest fixtures-format-to-their-canonical-text
  (doseq [f ["app.vs" "helpers.vs" "weird.vs" "coal-mine/problem_164.cljc" "coal-mine/problem_16.cljc"
             "coal-mine/problem_3.cljc"]]
    (let [canon (fixture (str "formatted/" f ".fmt"))]
      (is (= canon (fmt/format-string (fixture f))) f)
      (is (= canon (fmt/format-string canon)) (str f " (idempotent)")))))

(deftest empty-binding-vector-survives
  (testing "the slab-formatter regression (L10 family C): a binding form keeps its [] (the oracle's output)"
    (is (= "(defn f [x]\n  (let []\n    (+ x 1)))\n" (fmt/format-string "(defn f [x]\n  (let [] (+ x 1)))\n")) "l10-empty-binding-multiline")
    (is (= "(defn f [x]\n  (let []\n    (+ x 1)))\n" (fmt/format-string "(defn f [x]\n  (let [] (+ x 1)))")) "l10-no-newline")
    (is (= "(let []\n  x)\n" (fmt/format-string "(let [] x)\n")) "empty-binding-single")
    (is (= "(loop []\n  (when (more?) (step!) (recur)))\n" (fmt/format-string "(loop [] (when (more?) (step!) (recur)))")) "loop-empty-binding")
))

(deftest widths-are-utf-16-lengths
  (is (= 3 (fmt/-u16-len "abc")))
  (is (= 3 (fmt/-u16-len " — ")) "an em dash is 3 bytes, 1 unit")
  (is (= 1 (fmt/-u16-len "é")))
  (is (= 2 (fmt/-u16-len "😀")) "an astral char is 2 units")
  (is (= 0 (fmt/-u16-len "")))
  (is (= 4 (fmt/-last-line-width "ab\n — x")))
  (is (= 7 (fmt/-advance-col 5 "😀")))
  (is (= 2 (fmt/-nl-count "a\nb\n")))
  (is (= "   " (fmt/-spaces 3)))
  (is (= 200 (count (fmt/-spaces 200))))
  (is (= "a b c" (fmt/-join-sep (let [a (make-array 0)] (conj! a "a") (conj! a "b") (conj! a "c") a) " "))))

(deftest memo-is-scoped-to-a-format-string-form
  (let [root (cst/parse "(defn f [x] (let [a 1 b 2] (+ a b x)))")
        n (cst/form-at root 0)
        a (cst/cst-to-string (fmt/format-node n))
        b (cst/cst-to-string (fmt/format-node n))]
    (is (= a b))
    (is (nil? (aget fmt/-memo-box 0)) "standalone format-node runs unmemoised")
    (is (nil? (cst/cst-memo-cell n)) "and leaves no memo cell")
    (fmt/format-string "(a) (b)")
    (is (nil? (aget fmt/-memo-box 0)) "format-string clears the box after each form")))

(deftest vector-and-map-comments-survive
         ;; a quoted vector whose first element has comment lines above it and whose last has comments after it — a
         ;; kernel module's `body` — keeps every comment, and so does a map's comment after its last entry (both were
         ;; dropped: the vector emitted only the comments above elements after the first, neither its end comments)
         (let [v (fmt/format-string "(def body\n  '[;; the header\n    (a 1)\n    (b 2)\n    ;; the tail\n    ])\n")
               m (fmt/format-string "(def m\n  {:a 1\n   ;; after a\n   })\n")]
           (is (>= (.indexOf v ";; the header") 0))
           (is (>= (.indexOf v ";; the tail") 0))
           (is (< (.indexOf v ";; the header") (.indexOf v "(a 1)")
                  (.indexOf v "(b 2)") (.indexOf v ";; the tail")))
           (is (>= (.indexOf m ";; after a") 0))
           (is (= v (fmt/format-string v)))
           (is (= m (fmt/format-string m)))))
