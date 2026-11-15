(ns meta-merge-test
  (:require [clojure.test :refer [deftest is testing]]))

;; THE READER'S MERGED METADATA FORM (program-runtime.wat $atm / $mfm_merge). The reader keeps a symbol's metadata by
;; the symbol's TEXT for the whole read, so a name read with metadata twice in one file — the same private def in two
;; namespaces, legal Clojure — attaches twice to one entry, and the second attach is merged over the first. Its meta
;; FORM is what vs-def evaluates into the var's metadata (analyzer.vs def-var-meta-form) and what read-string gives the
;; value it reads (core.vs prog-h-misc-form-val), so the merge must hold each key ONCE, the outer attach's winning, as
;; Clojure's reader assocs an outer ^meta over the inner one's. MEASURED before (the six-the bake,
;; builder 51434c30): the merge concatenated, {:private true :private true}, and the literal duplicate-key refusal (UP1
;; finish unit 4) raised at load — "Duplicate key: :private", RUN-TRIP — the aegis broker program's three same-named
;; private defs walling MTA-E2E, steroids and G.2, and the three test/broker tests that compose both by-token stand-ins.
;; A key written twice in ONE ^{…} is still refused, as Clojure's reader refuses that map.

(ns meta-merge-test.a)
(def ^:private by-token "the first namespace's by-token" {:alg "a"})
(defn a-token [] by-token)

(ns meta-merge-test.b)
(def ^:private by-token "the second namespace's by-token" {:alg "b"})
(defn b-token [] by-token)

(ns meta-merge-test
  (:require [clojure.test :refer [deftest is testing]]))

(def ^{:k 1} ^{:k 2} outer-wins 0)
(def ^:dynamic ^:dynamic *twice* 0)

(defn- thrown-message [f]
  (try (f) nil (catch Exception e (ex-message e))))

(deftest a-private-def-in-two-namespaces-loads
  (testing "the file loaded: both defs ran, each with its own value"
    (is (= {:alg "a"} (meta-merge-test.a/a-token)))
    (is (= {:alg "b"} (meta-merge-test.b/b-token)))))

(deftest a-key-attached-twice-is-one-key
  (is (= 1 (:k (meta #'outer-wins))) "the outer ^{…} wins over the inner one, as Clojure's reader merges them")
  (is (true? (:dynamic (meta #'*twice*)))))

(deftest read-string-of-a-name-read-twice-with-metadata
  (testing "one read, the same symbol carrying the same key twice: each value carries it once"
    (let [v (read-string "[^:a x ^:a x]")]
      (is (= '[x x] v))
      (is (= {:a true} (meta (first v))))
      (is (= {:a true} (meta (second v))))))
  (testing "nested attaches on one symbol: the outer one's value wins"
    (is (= {:a true} (meta (read-string "^:a ^{:a 2} y"))))))

(deftest a-key-written-twice-in-one-map-is-still-refused
  (is (= "Duplicate key: :a" (thrown-message #(read-string "^{:a 1 :a 2} z")))))
