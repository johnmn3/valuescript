;; vs-test-timeout: 400
(ns rvs.deps-test
  "rvs.deps — the @deps bridge renderer: a tools.deps basis -> maven.lock.edn / deps_lock.json / deps.BUILD.bazel.
   Fixture: test/fixtures/deps/basis.edn (paths prefixed ROOT, the absolute checkout root the CLI would write; the
   test substitutes \"/abs/root\" and passes that as the root, so the relative jar paths open). New namespace: no records."
  {:vs/lang true}
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [rvs.deps :as d]
            [rvs.spec-keys :as k]))

(def basis (read-string (str/replace (slurp "bazel/rules_vs/test/fixtures/deps/basis.edn") "ROOT/" "/abs/root/")))
(def arts (d/artifacts basis "/abs/root"))

(deftest artifacts-shape
  (testing "Maven libs only (the :local/root lib is skipped), sorted by rules_jvm_external name"
    (is (= ["org_clojure_clojure" "org_clojure_data_json" "org_clojure_spec_alpha"] (mapv :name arts))))
  (testing "versions, urls, direct flags, the dependents edge"
    (let [by (into {} (map (fn [a] [(:name a) a]) arts))]
      (is (= "2.5.0" (:version (get by "org_clojure_data_json"))))
      (is (= "https://repo1.maven.org/maven2/org/clojure/data.json/2.5.0/data.json-2.5.0.jar" (:url (get by "org_clojure_data_json"))))
      (is (true? (:direct (get by "org_clojure_clojure"))))
      (is (false? (:direct (get by "org_clojure_spec_alpha"))))
      (is (= ["org_clojure_spec_alpha"] (:deps (get by "org_clojure_clojure"))))
      (is (= (k/sha (slurp "bazel/rules_vs/test/fixtures/deps/clojure-1.12.0.jar.txt")) (:sha256 (get by "org_clojure_clojure")))))))

(deftest renders-are-byte-stable
  (let [lock (d/render-lock-edn arts "1.12.0.1488")
        ld (k/sha lock)
        arts2 (d/artifacts (update basis :libs (fn [m] (into (sorted-map-by (fn [a b] (compare (str b) (str a)))) m))) "/abs/root")]
    (testing "a reordered basis renders the same bytes"
      (is (= lock (d/render-lock-edn arts2 "1.12.0.1488")))
      (is (= (d/render-json arts ld) (d/render-json arts2 ld)))
      (is (= (d/render-build arts ld) (d/render-build arts2 ld))))
    (testing "the lock is §3.2 :resolved :maven with sha256: digests"
      (let [m (read-string (second (str/split lock #"\n" 2)))]
        (is (= #{"org.clojure/clojure" "org.clojure/data.json" "org.clojure/spec.alpha"} (set (keys (get-in m [:resolved :maven])))))
        (is (str/starts-with? (get-in m [:resolved :maven "org.clojure/clojure" :digest]) "sha256:"))))
    (testing "the BUILD names every artifact as a java_import with its deps, nothing machine-local"
      (let [b (d/render-build arts ld)]
        (is (str/includes? b "name = \"org_clojure_clojure\""))
        (is (str/includes? b "deps = [\":org_clojure_spec_alpha\"]"))
        (is (not (str/includes? b "/abs/root")))
        (is (not (str/includes? (d/render-json arts ld) "/abs/root")))))
    (testing "the JSON lists direct deps and the lock digest"
      (is (str/includes? (d/render-json arts ld) (str "\"direct\":[\"org_clojure_clojure\",\"org_clojure_data_json\"],\"lock_digest\":\"" ld "\""))))))

(deftest negatives
  (testing "NEGATIVE: a basis whose jar is absent is refused, not rendered with a made-up digest"
    (is (thrown? Exception (d/artifacts (assoc-in basis [:libs 'org.clojure/clojure :paths] ["/abs/root/no/such.jar"]) "/abs/root"))))
  (testing "a basis with no Maven libs renders an empty hub"
    (let [e (d/artifacts {:deps {} :libs {} :mvn/repos {"central" {:url "https://repo1.maven.org/maven2/"}}} "/abs/root")]
      (is (= [] (vec e)))
      (is (str/includes? (d/render-json e "x") "\"artifacts\":{}")))))
