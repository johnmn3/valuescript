;; vs-test-timeout: 180
;; gaps: TS-UN.3
(ns un-one-path-test
  "Unit N of docs/type-system/PLAN.md (§3a's done bar: \"the compiler has one number path\";
   docs/type-system/UN-one-number-system.md §1.1, §3 N.6): the analyzer routes numbers, strings, literals, arity sets
   and def metadata the same way for every namespace. A namespace whose ns attr-map carries the old key (built here at
   run time, so this file does not carry it) is analyzed exactly as a plain one: the key is inert ns metadata, as any
   other unknown key is. And the marker's readers are gone from the source: nsc-lang?, text-chars-ns?, the marker test
   in num-ns?, and docs/semantics.md's two-model section.
   The ns contexts are built as test/vs/lu_noret_test.vs and the u1 skeletons build them (vs.analyzer-scope/nsc-new,
   nsc-set-meta! with a reader map form).
   Red today: vs.analyzer-scope/nsc-lang? reads the key (analyzer_scope.vs:1225), and every row below answers the
   language model's routing for the keyed namespace (analyzer.vs num-ns? 20338, text-chars-ns? 20190)."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.jit-wasm :as jw]
            [vs.reader :as rd]
            [vs.analyzer :as an]
            [vs.analyzer-scope :as sc]))

(defn- form [s] (jw/ir-nth (an/form-vec (rd/read-string-all s nil)) 0))

(defn- plain-ns [] (sc/nsc-new "un.plain"))
(defn- keyed-ns []
  (let [ns (sc/nsc-new "un.keyed")]
    (sc/nsc-set-meta! ns (form (str "{:vs" "/lang true}")))
    ns))

(defn- both [f] [(f (plain-ns)) (f (keyed-ns))])
(defn- same? [f] (let [[a b] (both f)] (= a b)))

(deftest a-keyed-ns-routes-numbers-as-a-plain-one
  (doseq [nm ["+" "-" "*" "/" "inc" "quot" "rem" "mod" "=" "<" "bit-and" "bit-shift-left"
              "unsigned-bit-shift-right" "unchecked-add" "long" "int" "byte" "float?" "integer?"]]
    (is (same? #(an/num-core-name % nm)) nm))
  (is (= ["vs.core/num-add" "vs.core/num-add"] (both #(an/num-core-name % "+"))))
  (is (= ["vs.core/num-div" "vs.core/num-div"] (both #(an/num-full-name % "clojure.core//"))))
  (is (same? #(an/num-full-name % "vs.core/byte"))))

(deftest a-keyed-ns-routes-strings-as-a-plain-one
  (is (= ["vs.core/char-count" "vs.core/char-count"] (both #(an/text-core-name % "count"))))
  (is (= ["vs.core/char-subs" "vs.core/char-subs"] (both #(an/text-core-name % "subs"))))
  (is (same? #(an/text-full-name % "clojure.string/index-of")))
  (is (same? #(an/subs-call-name % "vs.core/char-subs" 3))))

(deftest a-keyed-ns-reads-literals-as-a-plain-one
  ;; num-literal-node's kind: a float token is a Double, a long past i32 a Long, in both
  (doseq [lit ["1.0" "0.5" "4294967296" "9223372036854775807" "1" "99999999999999999999"]]
    (is (same? #(an/quote-num-kind (form lit) %)) lit))
  (is (not= 0 (an/quote-num-kind (form "1.0") (keyed-ns)))))

(deftest a-keyed-ns-checks-arities-and-keeps-def-meta
  (is (same? #(an/fn-arities-error (form "(fn ([x] 1) ([y] 2))") %)))
  (is (some? (an/fn-arities-error (form "(fn ([x] 1) ([y] 2))") (keyed-ns))))
  (is (= [true true] (both an/user-def-meta?))))

(deftest the-marker-readers-are-gone
  (let [scope (slurp "src/vs/analyzer_scope.vs")
        an-src (slurp "src/vs/analyzer.vs")]
    (is (not (str/includes? scope "(defn nsc-lang?")))
    (is (not (str/includes? an-src "(defn text-chars-ns?")))
    (is (not (str/includes? an-src "nsc-lang?")))
    (testing "num-ns? keeps only the dialect's test (UN §7 Q1), or is gone"
      (let [i (str/index-of an-src "(defn num-ns? ")]
        (is (or (nil? i)
                (str/starts-with? (subs an-src i) "(defn num-ns? [ns] (not (cljs-lowering? ns)))")))))))

(deftest semantics-md-has-one-model
  (let [doc (slurp "docs/semantics.md")]
    (is (not (str/includes? doc "## Which namespaces get the language's model")))
    (is (not (str/includes? doc "language namespace")))))
