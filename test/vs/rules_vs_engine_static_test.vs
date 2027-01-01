(ns rules-vs-engine-static-test
  "Static checks of the native engine's Bazel targets, bazel/rules_vs/engine (no Bazel: Bazel is venue-only).
   · every executable src/engine/aot/build.c compiles (each cc(\"<name>\" …) / cc_as(\"<name>\" …), but for its one
     object, vs-modc.o) is a cc_binary of engine/BUILD.bazel, and so is src/term/hosts/c's vs-embed;
   · every tree source the targets name exists in the tree, and the @vs repo exports it (vs/extensions.bzl);
   · every aot file a source #includes is a header its targets are given (:aot_headers), or Bazel's sandbox has none;
   · no target compiles a checkout path in (no -DVS_ROOT, -DVS_AOT_DIR), so the outputs cache by content; the C finds
     its sources beside itself instead (vs.c self_locate, vs-aot.c SELF_AOT; vs-embed-native.c asks the vs-aot beside it);
   · no target and no download of the engine's is Java's (operator, 2026-12-25: \"this is VS. It's not Java.\");
   · the engine extension's pins (engine/extensions.bzl, used by MODULE.bazel) equal the tree's: the linux wasmtime
     c-api = src/term/hosts/c/build's SHA; the darwin one is a 64-hex sha256;
   · the three platforms, linux_x86_64, darwin_arm64 and windows_x86_64, are declared;
   · the C toolchain is LLVM, clang + lld (John, 2026-11-30 9:51 PM ET): toolchains_llvm's pinned LLVM for linux and
     darwin, llvm-mingw for windows (no MSVC), and vs-up fetches pinned LLVM by digest; nothing names zig."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

(def R "bazel/rules_vs/")
(def AOT "src/engine/aot/")
(def build (slurp (str R "engine/BUILD.bazel")))
(def module (slurp (str R "MODULE.bazel")))
(def engine-ext (slurp (str R "engine/extensions.bzl")))
(def ext (slurp (str R "vs/extensions.bzl")))
(defn- code-of
  "text without its # comment lines: what Bazel reads (the comments say \"no MSVC\")."
  [text]
  (str/join "\n" (remove #(str/starts-with? (str/trim %) "#") (str/split-lines text))))

(def build-code
  "engine/BUILD.bazel without its comments: what Bazel reads (the header names the flags it does NOT pass)."
  (str/join "\n" (remove #(str/starts-with? (str/trim %) "#") (str/split-lines build))))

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
    (is (= ["vs-load" "vs-aot" "cc-wasm" "cc-wasm-boot" "vs-term" "vs" "vs-interp" "vs-unit" "vs-embed-native" "vs-boot" "test-run" "embed-ab" "builder-ab"]
           outs))
    (doseq [o outs]
      (testing o (is (contains? bins o))))
    (testing "vs-embed (src/term/hosts/c)" (is (contains? bins "vs-embed")))))

(defn- tree-sources
  "Every @vs//:tree/… path the engine's BUILD names, expanded from its AOT prefix."
  []
  (let [aot (map #(str AOT (second %)) (re-seq #"AOT \+ \"([^\" )]+)\"" build))
        aot-list (for [[_ body] (re-seq #"\[AOT \+ f for f in \[([^\]]+)\]\]" build)
                       [_ f] (re-seq #"\"([^\"]+)\"" body)]
                   (str AOT f))
        rows (map #(str AOT (second %)) (re-seq #"\"[a-z-]+\", \"(test/[^\"]+\.c)\"" build))
        direct (map second (re-seq #"\"@vs//:tree/([^\"]+\.[a-z]+)\"" build))
        term (for [[_ body] (re-seq #"\"@vs//:tree/src/term/hosts/c/\" \+ f for f in \[([^\]]+)\]" build)
                   [_ f] (re-seq #"\"([^\"]+)\"" body)]
               (str "src/term/hosts/c/" f))]
    (vec (distinct (concat aot aot-list rows direct term)))))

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

(deftest every-included-aot-file-is-declared
  ;; vs-interp-adapters.h is written by a genrule (:interp_adapters), not a file of the tree
  (let [given (set (map second (re-seq #"\"([^\"]+)\"" (second (re-find #"name = \"aot_headers\",\s*textual_hdrs = \[AOT \+ f for f in \[([^\]]+)\]" build)))))
        needs (fn [f] (->> (re-seq #"(?m)^\s*#\s*include\s+\"([^\"/]+)\"" (slurp (str AOT f)))
                           (map second)
                           (remove #{"vs-interp-adapters.h"})))]
    (is (contains? given "vs-load.c"))
    (doseq [f (distinct (concat (map #(str % ".c") ["vs-load" "vs-aot" "vs-term" "vs" "vs-interp" "vs-unit" "vs-embed-native" "vs-boot" "vs-modc"]) given))]
      (testing f (is (= [] (vec (remove given (needs f)))))))))

(deftest no-checkout-path-is-compiled-in
  (doseq [d ["-DVS_ROOT" "-DVS_AOT_DIR"]]
    (testing d (is (not (str/includes? build-code d)))))
  (testing "the C finds its sources beside itself when none is compiled in"
    (is (str/includes? (slurp (str AOT "vs.c")) "self_locate(self_aot, self_root)"))
    ;; vs-aot.c asks its own directory's parent first since 2665f33e8 (a digest-pinned vs-aot compiled with a builder's
    ;; -DVS_AOT_DIR must not read the builder's tree); this pin read the older `return *SELF_AOT ? SELF_AOT : ".";`
    ;; until 2026-12-04
    (is (str/includes? (slurp (str AOT "vs-aot.c")) "if (*SELF_AOT) return SELF_AOT;"))
    (is (str/includes? (slurp (str AOT "vs-embed-native.c")) "\"%s/vs-aot\", self_dir"))))

(deftest nothing-of-the-engines-is-java
  (doseq [[f text] [["engine/BUILD.bazel" build-code] ["engine/extensions.bzl" (code-of engine-ext)] ["aot/build.c" (slurp (str AOT "build.c"))]]]
    (testing f
      (doseq [w ["java" "jni" "jdk" "endive"]]
        (testing w (is (not (str/includes? (str/lower-case text) w))))))))

(defn- module-sha
  "The sha256 = \"…\" of the engine extension's repo rule named n (engine/extensions.bzl)."
  [n]
  (let [i (str/index-of engine-ext (str "name = \"" n "\""))
        tail (subs engine-ext i)]
    (second (re-find #"sha256 = \"([0-9a-f]+)\"" tail))))

(defn- line-field
  "f of the first line of text that p holds for."
  [text p f]
  (some #(when (p %) (f %)) (str/split-lines text)))

(deftest the-pins-are-the-trees
  (testing "the linux wasmtime c-api = src/term/hosts/c/build's SHA"
    (is (= (line-field (slurp "src/term/hosts/c/build") #(str/starts-with? % "SHA=") #(subs % 4))
           (module-sha "wasmtime_c_api_linux_x86_64")))))

(deftest the-three-platforms-are-declared
  (let [p (slurp (str R "engine/platforms/BUILD.bazel"))]
    (doseq [[n os cpu] [["linux_x86_64" "linux" "x86_64"] ["darwin_arm64" "macos" "aarch64"] ["windows_x86_64" "windows" "x86_64"]]]
      (testing n
        (is (str/includes? p (str "name = \"" n "\"")))
        (is (str/includes? p (str "\"@platforms//os:" os "\"")))
        (is (str/includes? p (str "\"@platforms//cpu:" cpu "\"")))))))

(def mingw-config (slurp (str R "engine/llvm_mingw/config.bzl")))

(deftest llvm-is-the-toolchain-for-all-three
  (testing "toolchains_llvm's pinned LLVM (clang + lld) is registered for linux_x86_64 and darwin_arm64"
    (is (str/includes? module "bazel_dep(name = \"toolchains_llvm\", version = \"1.13.0\")"))
    (is (str/includes? module "llvm = use_extension(\"@toolchains_llvm//toolchain/extensions:llvm.bzl\", \"llvm\")"))
    (is (str/includes? module "llvm_version = \"23.1.5\""))
    (is (str/includes? module "\"@llvm_toolchain//:all\"")))
  (testing "windows_x86_64 is llvm-mingw's clang + lld (x86_64-w64-mingw32), digest-pinned, no MSVC"
    (is (str/includes? module "\"@llvm_mingw//:toolchain\""))
    (is (= "e7a15a49a2ea95e9f3d8a9d0cfabe5052a4b10fb4777cc54de5a8c27b64bb701" (module-sha "llvm_mingw")))
    (is (str/includes? engine-ext "https://github.com/mstorsjo/llvm-mingw/releases/download/20261117/llvm-mingw-20261117-ucrt-ubuntu-22.04-x86_64.tar.xz"))
    (is (str/includes? engine-ext "target_compatible_with = [\"@platforms//os:windows\", \"@platforms//cpu:x86_64\"]"))
    (is (str/includes? mingw-config "_TRIPLE = \"x86_64-w64-mingw32\""))
    (is (str/includes? mingw-config "(\"ld\", \"bin/ld.lld\")"))
    (is (str/includes? mingw-config "\"-fuse-ld=lld\""))
    (is (not (str/includes? (str/lower-case (code-of (str module "\n" engine-ext "\n" mingw-config "\n" build-code))) "msvc"))))
  (testing "no host toolchain module"
    (is (not (str/includes? module "apple_support"))))
  (testing "sqlite3 from source, not the host's library"
    (is (str/includes? module "bazel_dep(name = \"sqlite3\""))
    (is (not (str/includes? build-code "-lsqlite3"))))
  (testing "a wasmtime c-api pin per platform, each a sha256 the vs-embed target selects"
    (doseq [n ["wasmtime_c_api_linux_x86_64" "wasmtime_c_api_darwin_arm64" "wasmtime_c_api_windows_x86_64"]]
      (testing n
        (is (re-matches #"[0-9a-f]{64}" (or (module-sha n) "")))
        (is (str/includes? build (str "\"@" n "//:wasmtime\"")))))))

(deftest module-bazel-keeps-only-the-sister-pins
  (testing "the engine's downloads come through its extension, not MODULE.bazel (whose 64-hex pins are the five sisters')"
    (is (str/includes? module "engine = use_extension(\"//engine:extensions.bzl\", \"engine\")"))
    (is (str/includes? module "use_repo(engine, \"llvm_mingw\", \"wasmtime_c_api_darwin_arm64\", \"wasmtime_c_api_linux_x86_64\", \"wasmtime_c_api_windows_x86_64\")"))
    (doseq [n ["llvm_mingw" "wasmtime_c_api_linux_x86_64" "wasmtime_c_api_darwin_arm64" "wasmtime_c_api_windows_x86_64"]]
      (testing n (is (not (str/includes? module (str "name = \"" n "\""))))))))

(deftest vs-up-is-build-c-with-one-define
  (testing "//engine:vs-up compiles aot/build.c itself with -DVS_UP, so its recipe is build.c's"
    (is (str/includes? build-code "name = \"vs-up\",\n    srcs = [AOT + \"build.c\"],\n    copts = COPTS + [\"-DVS_UP\"],")))
  (let [b (slurp (str AOT "build.c"))]
    (testing "build.c compiles no checkout path into vs, so out/vs is the same bytes from any checkout and from vs-up"
      (is (str/includes? b "  cc(\"vs\", 0, 0);"))
      (is (not (str/includes? b "-DVS_ROOT"))))
    (testing "vs-up fetches pinned LLVM clang + lld by digest, one per host: LLVM 23.1.5 (toolchains_llvm 1.13.0's
              digests) for Linux x64 and macOS ARM64, llvm-mingw 20261117 for Windows x64"
      (doseq [h ["f72edb0b36580ece7f52e23858f00c18fad4e87395ea7ad05d7e55c39f8fc78a"
                 "aba592b4a15e8f90c634c5367b51ec8418b8bcd2829865db331a17dc9418dcff"
                 "4d002e330a0f703625aa5ccbc37e96f8f824413e163bfc7336774aabd2c3a412"]]
        (is (str/includes? b h)))
      (is (str/includes? b "https://github.com/llvm/llvm-project/releases/download/llvmorg-23.1.5/LLVM-23.1.5-Linux-X64.tar.xz"))
      (is (str/includes? b "snprintf(ecc, sizeof ecc, \"%s -fuse-ld=lld\", clang);"))
      (is (str/includes? b "setenv(\"VS_ENGINE_CC\", ecc, 1);")))
    (testing "vs-up builds through vs-embed-native (JOB ER-NE-2: without it `bin/vs -e` exited 70), then writes the
              engine's source manifest, as build.c does"
      (let [embed (str/index-of b "cc(\"vs-embed-native\", x, 5);")
            up (str/index-of b "#ifdef VS_UP\n  /* vs-up builds what bin/vs runs")
            drivers (str/index-of b "cc_as(\"test-run\"")]
        (is (and embed up drivers (< embed up drivers))))
      (is (str/includes? b "  if (!engine_manifest_write(AOT, OUT)) { fprintf(stderr, \"vs-up: writing")))
    (testing "no checkout path in any executable: build.c maps <aot> out of __FILE__ and builds with no debug info
              (JOB ER-NE-2: vs-up and build.c with the same compiler differed by three absolute paths)"
      (is (str/includes? b "snprintf(pmap, sizeof pmap, \"-ffile-prefix-map=%s=aot\", AOT);"))
      (is (str/includes? b "  argv[a++] = pmap;\n  argv[a++] = \"-g0\";")))))

(deftest vs-tree-env-stands-alone
  (testing "--repo_env=VS_TREE with no vs.tree tag is the tree (JOB ER-NE-2: the empty tag list failed analysis)"
    (is (str/includes? ext "    paths = [env] if env else tags\n"))))

(deftest vs-checks-its-own-engine
  (testing "vs.c checks the sources of the engine it is part of (its own path), not $VS_AOT_DIR's launcher"
    (is (str/includes? (slurp (str AOT "vs.c")) "if (engine_stale(self_aot, outd, why, sizeof why))"))))

(deftest no-zig-anywhere
  (testing "John, 2026-11-30 9:51 PM ET: no zig — no file of the engine's toolchain or its doc names it"
    (doseq [f [(str R "MODULE.bazel") (str R "engine/BUILD.bazel") (str R "engine/extensions.bzl")
               (str R "engine/platforms/BUILD.bazel") (str R "engine/llvm_mingw/BUILD.bazel")
               (str R "engine/llvm_mingw/config.bzl") (str AOT "build.c") "docs/release/vs-first-run-native.md"]]
      (testing f (is (not (str/includes? (str/lower-case (slurp f)) "zig")))))))
