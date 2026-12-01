(ns rules-vs-engine-static-test
  "Static checks of the native engine's Bazel targets, bazel/rules_vs/engine (no Bazel: Bazel is venue-only).
   · every executable spike/chicory-selfhost/aot/build.c compiles (each cc(\"<name>\" …) / cc_as(\"<name>\" …)) is a
     cc_binary of engine/BUILD.bazel, and so is term/hosts/c's vs-embed;
   · every tree source the targets name exists in the tree, and the @vs repo exports it (vs/extensions.bzl);
   · no target compiles a checkout path in (no -DVS_ROOT, -DVS_AOT_DIR, -DVSEN_AOT_DIR), so the outputs cache by
     content; the C finds its sources beside itself instead (vs.c self_locate, vs-aot.c SELF_AOT);
   · MODULE.bazel's pins equal the tree's: the Endive jar = spike/chicory-selfhost/pins.sha256's wasm-1.2.0.jar, the
     linux wasmtime c-api = term/hosts/c/build's SHA; the darwin one is a 64-hex sha256;
   · both platforms, linux_x86_64 and darwin_arm64, are declared."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

(def R "bazel/rules_vs/")
(def AOT "spike/chicory-selfhost/aot/")
(def build (slurp (str R "engine/BUILD.bazel")))
(def module (slurp (str R "MODULE.bazel")))
(def ext (slurp (str R "vs/extensions.bzl")))

(defn- build-c-outputs
  "The executables aot/build.c compiles: the first string argument of each cc( / cc_as( call."
  []
  (->> (re-seq #"\bcc(?:_as)?\(\"([A-Za-z0-9-]+)\"" (slurp (str AOT "build.c")))
       (map second)
       distinct
       vec))

(defn- binaries
  "The cc_binary names engine/BUILD.bazel declares: name = \"…\" in cc_binary( blocks, and the (\"name\", \"src\")
   rows of its list comprehension."
  []
  (set (concat (map second (re-seq #"cc_binary\(\s*name = \"([^\"]+)\"" build))
               (map second (re-seq #"\(\"([a-z-]+)\", \"test/[^\"]+\.c\"\)" build)))))

(deftest every-build-c-output-is-a-cc-binary
  (let [outs (build-c-outputs)
        bins (binaries)]
    (is (= ["vs-load" "vs-aot" "vs-term" "vs" "vs-interp" "vs-embed-native" "vs-boot" "test-run" "embed-ab" "builder-ab"]
           outs))
    (doseq [o outs]
      (testing o (is (contains? bins o))))
    (testing "vs-embed (term/hosts/c)" (is (contains? bins "vs-embed")))))

(defn- tree-sources
  "Every @vs//:tree/… path the engine's BUILD names, expanded from its AOT / MODC prefixes."
  []
  (let [aot (map #(str AOT (second %)) (re-seq #"AOT \+ \"([^\"]+)\"" build))
        aot-list (for [[_ body] (re-seq #"\[AOT \+ f for f in \[([^\]]+)\]\]" build)
                       [_ f] (re-seq #"\"([^\"]+)\"" body)]
                   (str AOT f))
        modc (for [[_ body] (re-seq #"\[MODC \+ f for f in \[([^\]]+)\]\]" build)
                   [_ f] (re-seq #"\"([^\"]+)\"" body)]
               (str "spike/chicory-selfhost/emit-c/spike/modc/" f))
        rows (map #(str AOT (second %)) (re-seq #"\"[a-z-]+\", \"(test/[^\"]+\.c)\"" build))
        direct (map second (re-seq #"\"@vs//:tree/([^\"]+\.[a-z]+)\"" build))
        term (for [[_ body] (re-seq #"\"@vs//:tree/term/hosts/c/\" \+ f for f in \[([^\]]+)\]" build)
                   [_ f] (re-seq #"\"([^\"]+)\"" body)]
               (str "term/hosts/c/" f))]
    (vec (distinct (concat aot aot-list modc rows direct term)))))

(defn- exists? [p] (try (slurp p) true (catch :default _ false)))

(deftest every-named-source-exists-and-is-exported
  (let [srcs (tree-sources)]
    (is (< 20 (count srcs)))
    (doseq [s srcs]
      (testing s
        (is (exists? s))
        (is (some #(str/includes? ext (str "\"tree/" %))
                  [(str (subs s 0 (inc (str/last-index-of s "/"))) "*." (subs s (inc (str/last-index-of s "."))))
                   s]))))))

(deftest no-checkout-path-is-compiled-in
  (doseq [d ["-DVS_ROOT" "-DVS_AOT_DIR" "-DVSEN_AOT_DIR"]]
    (testing d (is (not (str/includes? build d)))))
  (testing "the C finds its sources beside itself when none is compiled in"
    (is (str/includes? (slurp (str AOT "vs.c")) "self_locate(self_aot, self_root)"))
    (is (str/includes? (slurp (str AOT "vs-aot.c")) "return *SELF_AOT ? SELF_AOT : \".\";"))
    (is (str/includes? (slurp (str AOT "vs-embed-native.c")) "if (*VSEN_AOT_DIR) snprintf(aot_dir"))))

(defn- module-sha
  "The sha256 = \"…\" of the MODULE.bazel repo rule named n."
  [n]
  (let [i (str/index-of module (str "name = \"" n "\""))
        tail (subs module i)]
    (second (re-find #"sha256 = \"([0-9a-f]+)\"" tail))))

(deftest the-pins-are-the-trees
  (testing "the Endive jar = pins.sha256"
    (is (= (second (re-find #"(?m)^([0-9a-f]{64})  wasm-1\.2\.0\.jar$" (slurp "spike/chicory-selfhost/pins.sha256")))
           (module-sha "endive_wasm_jar"))))
  (testing "the linux wasmtime c-api = term/hosts/c/build's SHA"
    (is (= (second (re-find #"(?m)^SHA=([0-9a-f]{64})$" (slurp "term/hosts/c/build")))
           (module-sha "wasmtime_c_api_linux_x86_64"))))
  (testing "the darwin arm64 c-api pin is a sha256"
    (is (re-matches #"[0-9a-f]{64}" (or (module-sha "wasmtime_c_api_darwin_arm64") "")))))

(deftest both-platforms-are-declared
  (let [p (slurp (str R "engine/platforms/BUILD.bazel"))]
    (is (str/includes? p "name = \"linux_x86_64\""))
    (is (str/includes? p "name = \"darwin_arm64\""))
    (is (str/includes? p "\"@platforms//os:macos\""))
    (is (str/includes? p "\"@platforms//cpu:aarch64\""))))
