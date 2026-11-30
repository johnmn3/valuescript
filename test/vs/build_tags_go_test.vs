(ns build-tags-go-test
  "vs.toolchain.build-tags-go (Bazel build-out W4-C): the Go Layer-1 tagger over the package-import table
   src/vs/toolchain/build_tags_go.edn. Pins: the table names only frozen-registry capabilities; the miniature's
   Go dep (test-fixtures/build/mini/go/minihttp, net/http) tags to runtime ∪ net/http in the §3.1 budget-map
   shape and validates through build-model; the os/exec FINDING fixture (test-fixtures/build/w4c/go/execer)
   reports os/exec as a finding naming the package and its import site AND mints no tag from it (both
   directions); an unknown package is a table-gap finding, never tagged nothing; an in-graph dep is not a gap;
   the jank leg has no tagger. Fixtures are read relative to the working directory (the tree root)."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.cap :as cap]
            [vs.toolchain.build-model :as bm]
            [vs.toolchain.build-tags-go :as tg]))

(def table (tg/load-table))

(defn- src [path] {:file path :text (slurp path)})

(defn- thrown-type [f] (try (f) ::none (catch Exception e (:type (ex-data e)))))

(def mini-path "test-fixtures/build/mini/go/minihttp/minihttp.go")
(def execer-path "test-fixtures/build/w4c/go/execer/execer.go")

(deftest table-is-registry-vocabulary
  (testing "the leg is W3-D's glojure sister keyword"
    (is (= :glojure (:leg table))))
  (testing "every capability the table can emit is a vs.cap registry key"
    (is (every? (fn [c] (contains? cap/capabilities c)) (:runtime table)))
    (is (every? (fn [c] (contains? cap/capabilities c))
                (mapcat (fn [[_ row]] (:caps row)) (:packages table)))))
  (testing "the fixtures' packages are covered: net/http, os, fmt as capability rows, os/exec as a finding"
    (is (set? (get-in table [:packages "net/http" :caps])))
    (is (set? (get-in table [:packages "os" :caps])))
    (is (set? (get-in table [:packages "fmt" :caps])))
    (is (= :process-spawn (get-in table [:packages "os/exec" :finding])))
    (is (not (contains? (get-in table [:packages "os/exec"]) :caps))))
  (testing "a table naming an unregistered capability is refused"
    (is (= :build-tags-go/unknown-capability
           (thrown-type #(tg/validate-table (assoc-in table [:packages "net/http" :caps] #{"wasi:process/spawn"}))))))
  (testing "a finding row cannot carry caps"
    (is (= :build-tags-go/finding-with-caps
           (thrown-type #(tg/validate-table (assoc-in table [:packages "os/exec" :caps] #{"wasi:cli/exit"})))))))

(deftest import-scanner
  (testing "single, aliased, blank, dot and block imports with comments; stops at the first declaration"
    (let [s (str "// header\npackage p\n\nimport \"fmt\"\nimport h \"net/http\"\n/* a\n import \"bogus\"\n*/\n"
                 "import (\n\t\"os\" // trailing\n\t_ \"time\"\n\t. \"strings\"\n\t// \"commented\"\n)\n\n"
                 "func f() { _ = \"import \\\"late\\\"\" }\n")]
      (is (= [["fmt" 4] ["net/http" 5] ["os" 10] ["time" 11] ["strings" 12]]
             (mapv (fn [i] [(:package i) (:line i)]) (tg/go-imports "x.go" s))))))
  (testing "the miniature's Go dep imports exactly net/http"
    (is (= [{:package "net/http" :file mini-path :line 4}] (tg/go-imports mini-path (slurp mini-path))))))

(deftest miniature-go-dep-tags
  (let [r (tg/tag-target table "//test-fixtures/build/mini/go/minihttp:minihttp" [(src mini-path)])
        inferred (get-in r [:caps :glojure])]
    (testing "budget-map shape: {:caps {:glojure #{…}}}, runtime ∪ net/http, no findings"
      (is (= [:glojure] (vec (keys (:caps r)))))
      (is (= (into (:runtime table) (get-in table [:packages "net/http" :caps])) inferred))
      (is (= [] (:findings r))))
    (testing "the inferred budget validates as a bazel.vs.edn target override through build-model"
      (is (map? (bm/validate {:bazel/version 1 :module {:name "m" :version "0"}
                              :targets [{:label "//go/minihttp:minihttp" :rule :glojure_library
                                         :caps (:caps r)}]}))))
    (testing "the measured Layer-2 set of the miniature program miniprobe (go1.27.3 wasip1, build_proof's
              preview1 table over its 28 imports) is inside the inferred set — the gate-(c) shape"
      (let [proven #{"wasi:io/poll" "wasi:cli/exit" "wasi:cli/environment" "wasi:clocks/wall-clock"
                     "wasi:clocks/monotonic-clock" "wasi:io/streams" "wasi:filesystem/types" "wasi:cli/stdout"
                     "wasi:cli/stderr" "wasi:cli/stdin" "wasi:random/random" "wasi:filesystem/preopens"
                     "wasi:sockets/tcp" "wasi:sockets/udp"}]
        (is (every? (fn [c] (contains? inferred c)) proven))))))

(deftest os-exec-finding-fixture
  (let [r (tg/tag-target table "//test-fixtures/build/w4c/go/execer:execer" [(src execer-path)])
        inferred (get-in r [:caps :glojure])
        f (first (:findings r))]
    (testing "direction 1 — the finding fires: one finding, naming os/exec and its import site"
      (is (= 1 (count (:findings r))))
      (is (= :process-spawn (:finding f)))
      (is (= "os/exec" (:package f)))
      (is (= {:file execer-path :line 8} (:site f)))
      (is (str/includes? (:reason f) "process spawn")))
    (testing "direction 2 — no tag minted: the inferred set is exactly runtime ∪ fmt, nothing from os/exec"
      (is (= (into (:runtime table) (get-in table [:packages "fmt" :caps])) inferred))
      (is (= #{} (:caps (first (filter (fn [i] (= "os/exec" (:package i))) (:imports r))))))
      (is (= :finding (:class (first (filter (fn [i] (= "os/exec" (:package i))) (:imports r))))))
      (is (not-any? (fn [c] (or (str/includes? c "process") (str/includes? c "exec"))) inferred)))
    (testing "the same target without the os/exec import infers the identical set (os/exec contributes nothing)"
      (is (= inferred
             (get-in (tg/tag-target table "//x:no-exec"
                                    [{:file "y.go" :text "package y\n\nimport \"fmt\"\n"}])
                     [:caps :glojure]))))))

(deftest table-gaps-and-deps
  (let [s {:file "z.go" :text "package z\n\nimport (\n\t\"fmt\"\n\t\"github.com/acme/widget\"\n\t\"example.com/mini/minihttp\"\n)\n"}
        r (tg/tag-target table "//z:z" [s])
        r2 (tg/tag-target table "//z:z" [s] {:deps {"example.com/mini/minihttp" #{"wasi:sockets/tcp"}}})]
    (testing "packages the table does not know are table-gap findings naming package + site"
      (is (= [{:finding :table-gap :package "github.com/acme/widget" :site {:file "z.go" :line 5}}
              {:finding :table-gap :package "example.com/mini/minihttp" :site {:file "z.go" :line 6}}]
             (mapv (fn [f] (dissoc f :reason)) (:findings r)))))
    (testing "an in-graph Go dep handed in by :deps is not a gap; its inferred caps join"
      (is (= ["github.com/acme/widget"] (mapv :package (:findings r2))))
      (is (contains? (get-in r2 [:caps :glojure]) "wasi:sockets/tcp")))))

(deftest jank-has-no-tagger
  (testing "asking for a jank Layer-1 tagger refuses — no inferred set can exist for the leg"
    (is (= :build-tags-go/no-tagger-for-leg
           (thrown-type #(tg/tag-leg :jank table "//j:j" [] {})))))
  (testing "the glojure leg dispatches to the table tagger"
    (is (= :glojure (:leg (tg/tag-leg :glojure table "//m:m" [(src mini-path)] {}))))))

;; ── vocabulary against wasi-capability-mapping-IMPL-PLAN (toby/bazel-plan bd9325cd0a, §1.1/§1.3/§5.1/§8.1),
;; W4-C corrections 2026-11-29. Discriminators: each assertion below FAILS on the pre-correction table.
(deftest vocabulary-matches-the-capability-plan
  (testing "§1.3 random = ISecureRandom | IInsecureRandom | IInsecureSeed: math/rand is the insecure pair, crypto/rand the secure grant"
    (is (= #{"wasi:random/insecure" "wasi:random/insecure-seed"} (get-in table [:packages "math/rand" :caps])))
    (is (= #{"wasi:random/insecure" "wasi:random/insecure-seed"} (get-in table [:packages "math/rand/v2" :caps])))
    (is (= #{"wasi:random/random"} (get-in table [:packages "crypto/rand" :caps]))))
  (testing "§5.1/§8.1: wasi:http/incoming-handler is export-direction (IHttpHandler) — never an import tag"
    (is (= :export (:direction (get cap/capabilities "wasi:http/incoming-handler"))))
    (is (every? (fn [c] (not= :export (:direction (get cap/capabilities c))))
                (concat (:runtime table) (mapcat (fn [[_ row]] (:caps row)) (:packages table)))))
    (is (= :build-tags-go/export-not-import
           (thrown-type #(tg/validate-table (update-in table [:packages "net/http" :caps] conj "wasi:http/incoming-handler")))))
    (is (= :build-tags-go/export-not-import
           (thrown-type #(tg/validate-table (update table :runtime conj "wasi:http/incoming-handler"))))))
  (testing "fetch → IHttpClient: net/http carries the client interface"
    (is (contains? (get-in table [:packages "net/http" :caps]) "wasi:http/outgoing-handler")))
  (testing "rows are closed over their stdlib reach: net/http ⊇ net's sockets (INetwork's udp-create included, §1.3)"
    (let [sockets (fn [p] (into #{} (filter (fn [c] (str/starts-with? c "wasi:sockets/"))
                                            (get-in table [:packages p :caps]))))]
      (is (= 7 (count (sockets "net"))))
      (is (= (sockets "net") (sockets "net/http")))))
  (testing "§8.1 timer → IWallClock + IMonotonicClock"
    (is (= #{"wasi:clocks/wall-clock" "wasi:clocks/monotonic-clock"} (get-in table [:packages "time" :caps])))))
