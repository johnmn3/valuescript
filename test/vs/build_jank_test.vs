(ns build-jank-test
  "vs.toolchain.build-jank (Bazel build-out W4-C): the jank leg — declared caps only, Layer-2 proof only.
   Fixtures: test-fixtures/build/w4c/jank/declared_ok.wasm and over_import.wasm, real wasm32-wasip1 modules
   from their .cpp sources (wasi-sdk 24 clang++, the rules_cc shape jank_library uses); over_import adds
   getentropy(), whose random_get import proves wasi:random/random, which the target does not declare.
   Pins: declarations validate through build-model (an unregistered name refuses); the ok module proves inside
   its declaration with headroom reported; the over-declared-import module FAILS naming the capability and the
   import; no tagger output exists for the leg (:inferred nil, :tagger :none); the lockfile entry is the proven
   set. Fixtures are read relative to the working directory (the tree root)."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.toolchain.bytes :as b]
            [vs.toolchain.build-jank :as jank]))

(b/init-bytes!)

(def dir "test-fixtures/build/w4c/jank/")
(defn- module [f] (slurp-bytes (str dir f)))
(defn- thrown [f] (try (f) ::none (catch Exception e e)))

(def declared
  #{"wasi:cli/stdout" "wasi:cli/stderr" "wasi:cli/exit" "wasi:io/streams" "wasi:filesystem/types"
    "wasi:clocks/wall-clock" "wasi:clocks/monotonic-clock" "wasi:cli/environment"})

(def config
  {:bazel/version 1
   :module {:name "mini" :version "0"}
   :targets [{:label "//jank/clock:clock" :rule :jank_library :caps {:jank declared}}
             {:label "//jank/bare:bare" :rule :jank_library}]})

(deftest declarations-validate
  (testing "the declared :jank budget is read through build-model's validation"
    (is (= declared (jank/declared-caps config "//jank/clock:clock"))))
  (testing "an unregistered declared name refuses at validation"
    (is (= :build-model/unknown-capability
           (:type (ex-data (thrown #(jank/declared-caps
                                     (assoc-in config [:targets 0 :caps :jank] #{"wasi:process/spawn"})
                                     "//jank/clock:clock")))))))
  (testing "a jank target with no declaration cannot build — there is no tagger to fall back on"
    (is (= :build-jank/no-declared-caps
           (:type (ex-data (thrown #(jank/declared-caps config "//jank/bare:bare"))))))))

(deftest declared-ok-proves-inside
  (let [r (jank/prove! declared (module "declared_ok.wasm"))]
    (testing "the proven set comes from build_proof over the built module"
      (is (= #{"wasi:cli/stdout" "wasi:cli/stderr" "wasi:cli/exit" "wasi:io/streams" "wasi:filesystem/types"
               "wasi:clocks/wall-clock" "wasi:clocks/monotonic-clock"}
             (:proven r))))
    (testing "proven ⊆ declared; declared − proven is headroom, not an error"
      (is (= [] (:over r)))
      (is (= #{"wasi:cli/environment"} (:headroom r))))
    (testing "no tagger output exists for the leg"
      (is (nil? (:inferred r)))
      (is (= :none (:tagger r))))
    (testing "the lockfile :caps entry is the proven set"
      (is (= {"//jank/clock:clock" {:jank (:proven r)}} (jank/lock-caps "//jank/clock:clock" r))))))

(deftest over-declared-import-fails-naming-the-capability
  (let [e (thrown #(jank/prove! declared (module "over_import.wasm")))
        d (ex-data e)]
    (testing "the proof fails with the undeclared-capability class"
      (is (= :build-jank/undeclared-capability (:type d))))
    (testing "it names the capability and the import that proved it"
      (is (= [{:capability "wasi:random/random" :imports ["wasi_snapshot_preview1/random_get"]}] (:over d)))
      (is (str/includes? (ex-message e) "wasi:random/random"))
      (is (str/includes? (ex-message e) "wasi_snapshot_preview1/random_get")))
    (testing "declaring the capability admits the same module"
      (is (= [] (:over (jank/prove! (conj declared "wasi:random/random") (module "over_import.wasm"))))))))
