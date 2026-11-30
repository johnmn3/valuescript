;; vs-test-timeout: 400
(ns rvs.tagger-test
  "rvs.tagger (the VS leg's Layer-1 tagger) and its table rvs.tags-vs. Run from the valuescript root:
     VS_ENGINE=wasmtime VS_LIB_ROOTS=$PWD/bazel/rules_vs/tools VS_TEST_DIR=bazel/rules_vs/test bin/vs test -v tagger_test
   New namespace: no records."
  {:vs/lang true}
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.cap :as cap]
            [rvs.tagger :as tg]
            [rvs.tags-vs :as tv]))

(def fixture "test-fixtures/build/mini/src/mini/")

(deftest table-names-are-capabilities
  (testing "every table value expands to registry names, every registry name is in vs.cap"
    (is (= [] (tg/table-problems)))
    (doseq [[_ vs] (concat tv/ns-table tv/sym-table) n vs]
      (is (seq (tg/expand-cap n)) n)
      (is (every? #(contains? cap/capabilities %) (tg/expand-cap n)) n)))
  (testing "NEGATIVE: a doctored table is refused, naming the bad entry"
    (let [bad {:ns-table {"vs.net" ["net" "bogus-family"]} :sym-table {"clojure.core/rand" ["wasi:nope/x"]}}]
      (is (= [[:ns-table "vs.net" "bogus-family"] [:sym-table "clojure.core/rand" "wasi:nope/x"]] (tg/table-problems bad)))
      (is (thrown? Exception (tg/check-table! bad))))))

(deftest miniature-is-pure
  (testing "the miniature's three VS namespaces reach no capability"
    (doseq [f ["core.cljc" "app.vs" "unused.vs"]]
      (let [t (tg/tag-source (slurp (str fixture f)))]
        (is (= #{} (:inferred t)) f)
        (is (= {} (:evidence t)) f)))
    (is (= "mini.app" (:ns (tg/tag-source (slurp (str fixture "app.vs"))))))))

(deftest core-names
  (let [t (tg/tag-source "(ns a.b) (defn f [] (println (rand-int 3)) (slurp \"x\"))")]
    (is (= "a.b" (:ns t)))
    (is (contains? (:inferred t) "wasi:cli/stdout"))
    (is (contains? (:inferred t) "wasi:random/random"))
    (is (contains? (:inferred t) "wasi:filesystem/types"))
    (is (contains? (:inferred t) "wasi:filesystem/preopens"))
    (is (= ["println"] (get (:evidence t) "wasi:cli/stdout")))))

(deftest requires-aliases-refers
  (testing "a required namespace tags; an aliased call resolves through the alias"
    (let [t (tg/tag-source "(ns a (:require [vs.http :as h] [vs.host :as host :refer [kv-get]])) (h/request {}) (host/net-connect 1) (kv-get 1)")]
      (is (contains? (:inferred t) "wasi:http/outgoing-handler"))
      (is (contains? (:inferred t) "wasi:sockets/tcp"))
      (is (contains? (:inferred t) "wasi:keyvalue/store"))
      (is (= ["h/request" "require vs.http"] (get (:evidence t) "wasi:http/outgoing-handler")))
      (is (= ["host/net-connect"] (get (:evidence t) "wasi:sockets/tcp")))))
  (testing "requiring vs.host alone tags nothing: its functions decide"
    (is (= #{} (:inferred (tg/tag-source "(ns a (:require [vs.host :as host])) (host/served)"))))))

(deftest java-and-js
  (let [t (tg/tag-source "(ns a (:import (java.time Instant) [java.nio.file Files])) (Instant/now) (System/getenv \"H\") (System/nanoTime) (Thread/sleep 1) (js/Date.) (js/console.log 1)")]
    (is (contains? (:inferred t) "wasi:clocks/wall-clock"))
    (is (contains? (:inferred t) "wasi:filesystem/types"))
    (is (contains? (:inferred t) "wasi:cli/environment"))
    (is (contains? (:inferred t) "wasi:clocks/monotonic-clock"))
    (is (contains? (:inferred t) "wasi:cli/stdout"))
    (is (= ["Instant/now" "Thread/sleep" "import java.time.Instant" "js/Date."] (get (:evidence t) "wasi:clocks/wall-clock")))))

(deftest reader-conditionals-every-branch
  (testing "a .cljc is tagged for every platform's branch (Layer 1 errs wide)"
    (let [t (tg/tag-source "(ns a) (defn now [] #?(:clj (System/currentTimeMillis) :cljs (js/performance.now))) #?@(:vs [(future 1)])")]
      (is (contains? (:inferred t) "wasi:clocks/wall-clock"))
      (is (contains? (:inferred t) "wasi:clocks/monotonic-clock"))
      (is (contains? (:inferred t) "vsx:threads"))))
  (testing "a require inside a reader conditional in the ns form counts"
    (is (contains? (:inferred (tg/tag-source "(ns a (:require #?(:clj [clojure.java.io :as io] :cljs [vs.file :as f])))"))
                   "wasi:filesystem/types"))))

(deftest negatives
  (testing "NEGATIVE: unreadable source is refused, not tagged empty"
    (is (thrown? Exception (tg/tag-source "(ns a) (defn f [")))
    (is (= :unreadable (try (tg/tag-source "(ns a) (defn f [") (catch Exception e (:rvs/tagger (ex-data e)))))))
  (testing "NEGATIVE: a non-manifest leaf fact is refused"
    (is (thrown? Exception (tg/read-leaf-facts ["{:label \"//x:y\"}"])))
    (is (thrown? Exception (tg/read-leaf-facts ["not edn ("])))))

(deftest manifest-shape
  (let [core (tg/caps-manifest "//src/mini:mini.core" (tg/tag-source (slurp (str fixture "core.cljc"))) {})
        dep (str (pr-str (assoc core :aggregate-world #{"wasi:cli/stdout"})))
        lf (tg/read-leaf-facts [dep])
        app (tg/caps-manifest "//src/mini:mini.app" (tg/tag-source (slurp (str fixture "app.vs"))) lf)]
    (is (= :layer1 (:caps/status core)))
    (is (= #{} (:aggregate-world core)))
    (is (= {"mini.core" {:vs {:inferred #{} :proven #{} :evidence {}}}} (:namespaces core)))
    (is (= "rvs.tagger" (get-in core [:analyzers :layer1 :id])))
    (is (= 64 (count (get-in core [:analyzers :layer1 :table-digest]))))
    (is (nil? (get-in core [:analyzers :layer2])))
    (testing "a dep's aggregate world enters as a leaf fact and reaches the consumer's aggregate"
      (is (= {"//src/mini:mini.core" #{"wasi:cli/stdout"}} (:leaf-facts app)))
      (is (= #{"wasi:cli/stdout"} (:aggregate-world app)))
      (is (= #{} (get-in app [:namespaces "mini.app" :vs :inferred]))))))
