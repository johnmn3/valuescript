(ns build-model-test
  "vs.toolchain.build-model (Bazel build-out W1-A; IMPL-PLAN §3.1, §3.2): the
   bazel.vs.edn validator and the bazel.lock.edn read/write. Every schema
   violation class is asserted by its ex-data :type; the lockfile
   write→read→write round-trip is byte-identical; the skeleton lock carries
   the census digest and the empty :caps map W4 owns."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.cap :as cap]
            [vs.toolchain.build-model :as model]
            [vs.toolchain.sha256 :as sha]))

(defn- violation
  "The ex-data :type validate throws for config under opts, or ::none when it validates."
  ([config] (violation config {}))
  ([config opts]
   (try (model/validate config opts) ::none
        (catch Exception e (:type (ex-data e))))))

(def valid-full
  {:bazel/version 1
   :module {:name "valuescript" :version "0.0.1"}
   :deps {:maven ["a/b 1.0"] :pip ["requests==2.32"]}
   :sisters {:lpy {:runtime "src/hosts/lpy"} :jvm {:runtime "src/hosts/jvm" :version "21"}}
   :targets [{:label "//src/vs:vs.net" :unit :ns
              :caps #{"wasi:sockets/network" "wasi:sockets/tcp"}
              :deps ["//src/vs:vs.host"]}
             {:label "//src/vs:vs.host" :unit :record
              :caps {:vs #{"wasi:cli/stdout"} :lpy #{}}}]
   :cache {:instance "team/local"}
   :paths ["src"]
   :reload {"vs.core" :wait-crossing}})

(deftest valid-configs
  (testing "a minimal config validates and is returned"
    (let [c {:bazel/version 1 :module {:name "x" :version "0"}}]
      (is (= c (model/validate c)))))
  (testing "a full config — deps, sisters, targets with flat and per-sister caps — validates"
    (is (= valid-full (model/validate valid-full))))
  (testing "with :labels supplied, deps edges that resolve validate"
    (is (= valid-full
           (model/validate valid-full {:labels #{"//src/vs:vs.net" "//src/vs:vs.host"}}))))
  (testing "read-config parses text and validates it"
    (is (= {:bazel/version 1 :module {:name "x" :version "0"}}
           (model/read-config "{:bazel/version 1 :module {:name \"x\" :version \"0\"}}"))))
  (testing "every name in the vs.cap registry is accepted in a caps budget"
    (is (= ::none (violation {:bazel/version 1 :module {:name "x" :version "0"}
                              :targets [{:label "//a:b" :caps (set (keys cap/capabilities))}]})))))

(deftest label-parsing
  (testing "the generated shape //<dir>:<ns-name>"
    (is (= {:repo nil :package "src/vs" :name "vs.net" :label "//src/vs:vs.net"}
           (model/parse-label "//src/vs:vs.net"))))
  (testing "a name defaults to the package's last segment"
    (is (= {:repo nil :package "src/vs/net" :name "net" :label "//src/vs/net"}
           (model/parse-label "//src/vs/net"))))
  (testing "an external repository prefix"
    (is (= {:repo "deps" :package "a" :name "b" :label "@deps//a:b"}
           (model/parse-label "@deps//a:b"))))
  (testing "the root package"
    (is (= {:repo nil :package "" :name "b" :label "//:b"}
           (model/parse-label "//:b"))))
  (testing "label? agrees"
    (is (model/label? "//src/vs:vs.net"))
    (is (not (model/label? "src/vs:vs.net")))
    (is (not (model/label? "//")))
    (is (not (model/label? "//a//b")))
    (is (not (model/label? "//a:")))
    (is (not (model/label? 42)))))

(deftest violation-classes
  (testing "the top level and its closed key set"
    (is (= :build-model/not-a-map (violation [1 2])))
    (is (= :build-model/unknown-key
           (violation {:bazel/version 1 :module {:name "x" :version "0"} :bogus 1})))
    (is (= :build-model/unknown-key
           (violation {:bazel/version 1 :module {:name "x" :version "0"} :caps #{}}))))
  (testing "version and module"
    (is (= :build-model/bad-version (violation {:module {:name "x" :version "0"}})))
    (is (= :build-model/bad-version
           (violation {:bazel/version 2 :module {:name "x" :version "0"}})))
    (is (= :build-model/bad-module (violation {:bazel/version 1})))
    (is (= :build-model/bad-module
           (violation {:bazel/version 1 :module {:name "x"}}))))
  (testing "deps, sisters, cache, paths, reload"
    (is (= :build-model/bad-deps
           (violation {:bazel/version 1 :module {:name "x" :version "0"} :deps {:cargo ["x"]}})))
    (is (= :build-model/bad-deps
           (violation {:bazel/version 1 :module {:name "x" :version "0"} :deps {:maven "a/b"}})))
    (is (= :build-model/bad-sister
           (violation {:bazel/version 1 :module {:name "x" :version "0"} :sisters {:lpy {}}})))
    (is (= :build-model/bad-sister
           (violation {:bazel/version 1 :module {:name "x" :version "0"} :sisters []})))
    (is (= :build-model/bad-cache
           (violation {:bazel/version 1 :module {:name "x" :version "0"} :cache {:bogus "x"}})))
    (is (= :build-model/bad-cache
           (violation {:bazel/version 1 :module {:name "x" :version "0"} :cache {:instance 3}})))
    (is (= :build-model/bad-paths
           (violation {:bazel/version 1 :module {:name "x" :version "0"} :paths "src"})))
    (is (= :build-model/bad-reload
           (violation {:bazel/version 1 :module {:name "x" :version "0"} :reload {"vs.core" "wait"}}))))
  (testing "targets: shape, labels, units"
    (is (= :build-model/bad-target
           (violation {:bazel/version 1 :module {:name "x" :version "0"} :targets [{:unit :ns}]})))
    (is (= :build-model/bad-target
           (violation {:bazel/version 1 :module {:name "x" :version "0"} :targets [42]})))
    (is (= :build-model/bad-label
           (violation {:bazel/version 1 :module {:name "x" :version "0"}
                       :targets [{:label "src/vs:vs.net"}]})))
    (is (= :build-model/bad-label
           (violation {:bazel/version 1 :module {:name "x" :version "0"}
                       :targets [{:label "//a:b" :deps ["a/c"]}]})))
    (is (= :build-model/bad-unit
           (violation {:bazel/version 1 :module {:name "x" :version "0"}
                       :targets [{:label "//a:b" :unit :file}]})))
    (is (= ::none
           (violation {:bazel/version 1 :module {:name "x" :version "0"}
                       :targets [{:label "//a:b" :unit :lib}]}))))
  (testing "caps: shape and the registry vocabulary, flat and per-sister"
    (is (= :build-model/bad-caps
           (violation {:bazel/version 1 :module {:name "x" :version "0"}
                       :targets [{:label "//a:b" :caps ["wasi:io/streams"]}]})))
    (is (= :build-model/bad-caps
           (violation {:bazel/version 1 :module {:name "x" :version "0"}
                       :targets [{:label "//a:b" :caps {:lpy ["wasi:io/streams"]}}]})))
    (is (= :build-model/unknown-capability
           (violation {:bazel/version 1 :module {:name "x" :version "0"}
                       :targets [{:label "//a:b" :caps #{"wasi:bogus/x"}}]})))
    (is (= :build-model/unknown-capability
           (violation {:bazel/version 1 :module {:name "x" :version "0"}
                       :targets [{:label "//a:b" :caps {:lpy #{"wasi:bogus/x"}}}]}))))
  (testing "deps edges against the known label set"
    (is (= :build-model/unresolved-dep
           (violation {:bazel/version 1 :module {:name "x" :version "0"}
                       :targets [{:label "//a:b" :deps ["//a:zzz"]}]}
                      {:labels #{"//a:b"}})))))

(deftest lockfile
  (testing "the skeleton lock's shape (§3.2; :caps is W4's to populate)"
    (let [lock (model/skeleton-lock "census-fixture")]
      (is (= #{:resolved :targets :caps :generated-digest} (set (keys lock))))
      (is (= {} (:resolved lock)))
      (is (= {} (:targets lock)))
      (is (= {} (:caps lock)))
      (is (= (sha/hex "census-fixture") (:generated-digest lock)))
      (is (= 64 (count (:generated-digest lock))))))
  (testing "write→read→write is byte-identical"
    (let [lock {:resolved {:maven {"a/b" {:version "1.0" :digest "d1" :source "central"}}}
                :targets {"//a:b" {:units {"u1" {:digest "d2" :records ["r1" "r2"]}}}}
                :caps {"//a:b" {:vs #{"wasi:io/streams" "wasi:cli/stdout"}}}
                :generated-digest "abc"}
          text (model/lock->text lock)]
      (is (= lock (model/read-lock text)))
      (is (= text (model/lock->text (model/read-lock text))))))
  (testing "the canonical render sorts map keys and set members"
    (is (= "{:a [\"x\" :y] :b #{1 2 3} :c {}}"
           (model/render-edn {:b #{3 1 2} :a ["x" :y] :c {}}))))
  (testing "read-lock refuses a foreign top-level key"
    (is (= :build-model/bad-lock
           (try (model/read-lock "{:resolved {} :bogus 1}")
                (catch Exception e (:type (ex-data e))))))))
