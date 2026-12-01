(ns build-gen-test
  "W1-C gate suite for vs.toolchain.build-gen (IMPL-PLAN §5 W1-C): ns-form walk (require lists,
   prefix lists, #? features), per-sister applicability, deps resolved to labels, overrides
   merging with the unknown-label error, and byte-stable regeneration — all over a local fixture
   (in-test file data; no fixture tree exists under test-fixtures/build/ yet)."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.toolchain.build-gen :as gen]))

(def sisters [:vs :clj :cljs])

(def fixture-files
  [{:path "src/mini/core.vs"
    :text "(ns mini.core \"the core\" {:vs/lang true}
             (:require [mini.util :as u]
                       clojure.string
                       (mini.deep [sub :as s] plain))) "}
   {:path "src/mini/util.vs"
    :text "(ns mini.util (:require [mini.core]))"}
   {:path "src/mini/deep/sub.vs"
    :text "(ns mini.deep.sub)"}
   {:path "src/mini/deep/plain.vs"
    :text "(ns mini.deep.plain)"}
   {:path "src/mini/feat.cljc"
    :text "(ns mini.feat
             (:require #?(:clj [mini.jvm :as j] :cljs [mini.web :as w])))"}
   {:path "src/mini/jvm.vs"
    :text "(ns mini.jvm)"}
   {:path "src/mini/web.vs"
    :text "(ns mini.web)"}])

(def targets (gen/generate-targets fixture-files sisters))
(def by-ns (into {} (map (fn [t] [(:ns t) t]) targets)))

(deftest parse-ns-forms
  (testing "name, requires (vector, bare and prefix-list forms), no features"
    (let [p (gen/parse-ns (:text (first fixture-files)))]
      (is (= 'mini.core (:name p)))
      (is (= '[mini.util clojure.string mini.deep.sub mini.deep.plain] (:requires p)))
      (is (= #{} (:features p)))))
  (testing "reader-conditional features are collected from the ns form"
    (let [p (gen/parse-ns (:text (nth fixture-files 4)))]
      (is (= 'mini.feat (:name p)))
      (is (= #{:clj :cljs} (:features p)))
      (is (= '[mini.jvm mini.web] (:requires p)))))
  (testing "a text with no ns form parses to nil"
    (is (nil? (gen/parse-ns "(defn f [] 1)")))))

(deftest target-shape
  (testing "one target per namespace, label //<dir>:<ns>, :unit :ns default"
    (is (= 7 (count targets)))
    (is (= "//src/mini:mini.core" (:label (get by-ns 'mini.core))))
    (is (= "//src/mini/deep:mini.deep.sub" (:label (get by-ns 'mini.deep.sub))))
    (is (every? #(= :ns (:unit %)) targets))
    (is (= ["src/mini/core.vs"] (:srcs (get by-ns 'mini.core)))))
  (testing "deps resolve to walked namespaces only; the raw requires are kept"
    (is (= ["//src/mini/deep:mini.deep.plain" "//src/mini/deep:mini.deep.sub" "//src/mini:mini.util"]
           (:deps (get by-ns 'mini.core))))
    (is (= '[clojure.string mini.deep.plain mini.deep.sub mini.util]
           (:requires (get by-ns 'mini.core))))))

(deftest sister-applicability
  (testing "no #? -> every project sister"
    (is (= [:clj :cljs :vs] (:sisters (get by-ns 'mini.core)))))
  (testing "#? legs -> exactly the sisters the features name"
    (is (= [:clj :cljs] (:sisters (get by-ns 'mini.feat))))
    (is (= [:clj :cljs] (:features (get by-ns 'mini.feat))))))

(deftest overrides-merge
  (testing "an override changes exactly its target"
    (let [merged (gen/merge-overrides targets [{:label "//src/mini:mini.util" :unit :lib}])
          m (into {} (map (fn [t] [(:ns t) t]) merged))]
      (is (= 7 (count merged)))
      (is (= :lib (:unit (get m 'mini.util))))
      (is (= (get by-ns 'mini.core) (get m 'mini.core)))
      (is (= (get by-ns 'mini.feat) (get m 'mini.feat)))))
  (testing "an override naming an unseen target is an error, not a silent extra"
    (let [err (try (gen/merge-overrides targets [{:label "//src/mini:mini.ghost" :unit :lib}])
                   nil
                   (catch Exception e e))]
      (is (some? err))
      (is (= :build-gen/unknown-override (:type (ex-data err))))))
  (testing "a declared sister-leg target (non-VS :rule) is not an override: no error, no extra ns target"
    (let [merged (gen/merge-overrides targets [{:label "//:miniprobe" :rule :glojure_program}
                                               {:label "//:mini_paths" :rule :basilisp_library}])]
      (is (= targets merged))
      (is (gen/leg-target? {:label "//:miniprobe" :rule :glojure_program}))
      (is (not (gen/leg-target? {:label "//:x" :rule :vs_library})))
      (is (not (gen/leg-target? {:label "//:x" :unit :lib})))))
  (testing "an unseen label under a VS rule is still an error"
    (let [err (try (gen/merge-overrides targets [{:label "//src/mini:mini.ghost" :rule :vs_library}])
                   nil
                   (catch Exception e e))]
      (is (= :build-gen/unknown-override (:type (ex-data err)))))))

(deftest regeneration-byte-stable
  (testing "generating and rendering twice over the same tree is byte-identical"
    (let [a (gen/render-targets (gen/generate-targets fixture-files sisters)
                                {:census "abc" :bazel-vs-edn "def"})
          b (gen/render-targets (gen/generate-targets fixture-files sisters)
                                {:census "abc" :bazel-vs-edn "def"})]
      (is (= a b))
      (is (str/starts-with? a ";; build/targets.edn"))
      (is (str/includes? a ";; census-digest: abc")))))
