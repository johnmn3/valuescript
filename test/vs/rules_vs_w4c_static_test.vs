(ns rules-vs-w4c-static-test
  "Static checks of W4-C's rules_vs Starlark (no Bazel: Bazel is venue-only) and the sister-leg target rendering.
   · the gate workspace bazel/rules_vs/examples/w4c/BUILD.bazel: every capability string it declares is a vs.cap
     registry name; every source it names exists in the tree through its symlinks (go → test-fixtures/build/mini/go,
     fx → test-fixtures/build/w4c); the glojure targets equal vs.toolchain.build-starlark-legs' rendering of their
     bazel.vs.edn override form, byte for byte.
   · rules_vs MODULE.bazel: every sister.runtime pin is a 64-hex sha256; the glojure pin is the measured
     reproducible digest (c1ba8325…), not W3-D's path-dependent rehearsal digest (12bf3f5c…).
   · jank/defs.bzl never reaches the Go tagger (no Layer-1 tagger for jank) and runs the declared proof;
     go/defs.bzl runs both the tagger and the inferred proof.
   · rendering refuses an unregistered capability and an undeclared jank target."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.cap :as cap]
            [vs.toolchain.build-starlark-legs :as legs]))

(def R "bazel/rules_vs/")
(def build (slurp (str R "examples/w4c/BUILD.bazel")))
(def module (slurp (str R "MODULE.bazel")))
(def go-defs (slurp (str R "go/defs.bzl")))
(def jank-defs (slurp (str R "jank/defs.bzl")))

(defn- quoted-strings [s]
  (loop [i 0 acc []]
    (let [a (str/index-of s "\"" i)]
      (if (nil? a) acc
          (let [b (str/index-of s "\"" (inc a))]
            (if (nil? b) acc (recur (inc b) (conj acc (subs s (inc a) b)))))))))

(defn- thrown-type [f] (try (f) ::none (catch Exception e (:type (ex-data e)))))

(deftest gate-workspace-caps-are-registry-names
  (let [caps (filterv (fn [s] (or (str/starts-with? s "wasi:") (str/starts-with? s "vsx:"))) (quoted-strings build))]
    (is (= 8 (count caps)))
    (is (every? (fn [c] (contains? cap/capabilities c)) caps))))

(deftest gate-workspace-sources-exist
  (let [srcs (filterv (fn [s] (or (str/starts-with? s "go/") (str/starts-with? s "fx/"))) (quoted-strings build))
        tree (fn [s] (if (str/starts-with? s "go/")
                       (str "test-fixtures/build/mini/go/" (subs s 3))
                       (str "test-fixtures/build/w4c/" (subs s 3))))]
    (is (= 5 (count srcs)))
    (is (every? (fn [s] (string? (slurp (tree s)))) srcs))))

(deftest glojure-targets-render-byte-equal
  (is (str/includes? build (legs/render-target {:rule :glojure_library :name "minihttp"
                                                :srcs ["go/minihttp/minihttp.go"]
                                                :importpath "example.com/mini/minihttp"})))
  (is (str/includes? build (legs/render-target {:rule :glojure_program :name "miniprobe"
                                                :srcs ["go/cmd/miniprobe/main.go"] :deps [":minihttp"]})))
  (is (str/includes? build (legs/render-target {:rule :glojure_library :name "execer"
                                                :srcs ["fx/go/execer/execer.go"] :fail_on_findings false
                                                :importpath "example.com/w4c/execer"}))))

(deftest jank-rendering-validates-declared-caps
  (testing "a declared jank target renders its caps dict sorted"
    (let [s (legs/render-target {:rule :jank_library :name "j" :cc_srcs ["fx/jank/declared_ok.cpp"]
                                 :caps {:jank #{"wasi:cli/stdout" "wasi:cli/exit"}}})]
      (is (str/includes? s "caps = {\"jank\": [\n        \"wasi:cli/exit\",\n        \"wasi:cli/stdout\",\n    ]},"))))
  (testing "an unregistered declared name refuses"
    (is (= :build-model/unknown-capability
           (thrown-type #(legs/render-target {:rule :jank_library :name "j" :caps {:jank #{"wasi:process/spawn"}}})))))
  (testing "an undeclared jank target refuses"
    (is (= :build-starlark-legs/jank-undeclared
           (thrown-type #(legs/render-target {:rule :jank_library :name "j" :cc_srcs ["a.cpp"]}))))))

(deftest module-pins
  (let [pins (filterv (fn [s] (= 64 (count s))) (quoted-strings module))]
    (is (= 2 (count pins)))
    (is (every? (fn [p] (every? (fn [c] (str/includes? "0123456789abcdef" (str c))) p)) pins))
    (is (str/includes? module "c1ba83251ee20b63f97b80336f6dc88065cd0809cd5cfc03ee78ad199e123fdd"))
    (is (not (str/includes? module "sha256 = \"12bf3f5c")))))

(deftest leg-rules-wire-the-right-layers
  (testing "jank: declared proof, never the Go tagger"
    (is (not (str/includes? jank-defs "tags_action")))
    (is (str/includes? jank-defs "proof_action(ctx, label_text, \"jank\", module, declared, \"declared\", proof)"))
    (is (str/includes? jank-defs "inferred = None")))
  (testing "go: the tagger and the inferred proof"
    (is (str/includes? go-defs "tags_action(ctx, label_text"))
    (is (str/includes? go-defs "proof_action(ctx, label_text, \"glojure\", module, inferred, \"inferred\", proof)"))))
