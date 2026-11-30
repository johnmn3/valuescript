(ns rules-vs-w4c-static-test
  "Static checks of W4-C's rules_vs Starlark (no Bazel: Bazel is venue-only) and the sister-leg target rendering.
   · the gate workspace bazel/rules_vs/examples/w4c/BUILD.bazel: every capability string it declares is a vs.cap
     registry name; every source it names exists in the tree through its symlinks (go → test-fixtures/build/mini/go,
     fx → test-fixtures/build/w4c); the glojure targets equal vs.toolchain.build-starlark-legs' rendering of their
     bazel.vs.edn override form, byte for byte.
   · rules_vs MODULE.bazel: every sister.runtime pin is a 64-hex sha256; the glojure pin is the measured
     reproducible linux/amd64 static digest (3150d5b9…; re-pinned from c1ba8325…, a wasip1/wasm build), not W3-D's
     path-dependent rehearsal digest (12bf3f5c…); the W4C-A command pins GOOS/GOARCH/CGO_ENABLED; the jank deb pin is
     committed in the CAS stand-in with its manifest and staged from there by W4C-E/E2.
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
;; W4C-A/D/E venue receipts (J 6:24–6:26 PM ET): the re-derived glojure pin, the jank deb in the CAS stand-in.
(def glj-pin "3150d5b90430aef5387bddeb43abf9cd2932698eb3e4fa99ca82319803640c1e")
(def jank-deb-pin "ca6bf45367dfa3dfef0c65ef88f78f9e22d078235f9187c14e8911d25c47a0df")
(def jobs (slurp (str R "docs/W4C-JOB-REQUESTS.md")))
(def standin "lanes/sister-runtimes/cas-standin/")

(defn- quoted-strings [s]
  (loop [i 0 acc []]
    (let [a (str/index-of s "\"" i)]
      (if (nil? a) acc
          (let [b (str/index-of s "\"" (inc a))]
            (if (nil? b) acc (recur (inc b) (conj acc (subs s (inc a) b)))))))))

(defn- thrown-type [f] (try (f) ::none (catch Exception e (:type (ex-data e)))))

(deftest gate-workspace-caps-are-registry-names
  (let [caps (filterv (fn [s] (or (str/starts-with? s "wasi:") (str/starts-with? s "vsx:"))) (quoted-strings build))]
    (is (= 20 (count caps)))  ; 8 (cc fixtures) + 12 (jank-source baseline)
    (is (every? (fn [c] (contains? cap/capabilities c)) caps))))

(deftest gate-workspace-sources-exist
  (let [srcs (filterv (fn [s] (or (str/starts-with? s "go/") (str/starts-with? s "fx/"))) (quoted-strings build))
        tree (fn [s] (if (str/starts-with? s "go/")
                       (str "test-fixtures/build/mini/go/" (subs s 3))
                       (str "test-fixtures/build/w4c/" (subs s 3))))]
    (is (= 7 (count srcs)))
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
    (is (= 5 (count pins)))  ; glojure, wasi_sdk, jank, jank_wasm, binaryen
    (is (every? (fn [p] (every? (fn [c] (str/includes? "0123456789abcdef" (str c))) p)) pins))
    (is (str/includes? module (str "sha256 = \"" glj-pin "\"")))
    (is (not (str/includes? module "sha256 = \"c1ba8325")))   ; the wasip1/wasm build (W4C-A venue FAIL)
    (is (not (str/includes? module "sha256 = \"12bf3f5c")))))

;; ── W4C-A/D/E venue receipts (RAN / FAIL on J, 6:24–6:26 PM ET): fixed at their producers.

(deftest glojure-pin-names-its-platform
  (testing "the filed glj build pins toolchain, platform and cgo, so J reproduces the box digest"
    (is (str/includes? jobs "env GOOS=linux GOARCH=amd64 GOAMD64=v1 CGO_ENABLED=0 GOEXPERIMENT= GOTOOLCHAIN=go1.27.3 GOFLAGS=-buildvcs=false go build -trimpath -o glj ./cmd/glj"))
    (is (str/includes? jobs (str "expect " glj-pin)))
    (is (not (str/includes? jobs "expect c1ba8325"))))
  (testing "MODULE.bazel's platform for the pin is the command's GOOS-GOARCH"
    (is (str/includes? module "platform = \"linux-amd64\",\n    sha256 = \"3150d5b9")))
  (testing "the CAS stand-in manifest records the pin and the digests it is not"
    (let [m (read-string (slurp (str standin "manifests/glojure.edn")))]
      (is (= glj-pin (get-in m [:w4c-pin :sha256])))
      (is (contains? (get-in m [:w4c-pin :superseded]) "c1ba83251ee20b63f97b80336f6dc88065cd0809cd5cfc03ee78ad199e123fdd"))
      (is (contains? (get-in m [:w4c-pin :not-pinned]) "d02339501428938dc1ae3d1327adbed8615b6705342a421d29a2c8a7c848b312")))))

(deftest jank-deb-is-in-the-cas-stand-in
  (let [m (read-string (slurp (str standin "manifests/jank.edn")))
        blob (str standin "cas/" jank-deb-pin)]
    (testing "manifest = MODULE.bazel sister_jank pin; the blob is committed at its digest path"
      (is (= jank-deb-pin (get-in m [:artifact :sha256])))
      (is (= (str "cas/" jank-deb-pin) (get-in m [:cas :blob])))
      (is (str/includes? module (str "sha256 = \"" jank-deb-pin "\"")))
      (is (str/includes? (slurp (str standin "cas/.gitignore")) "*")))  ; the blob is force-added, the one exception
    (testing "W4C-E and W4C-E2 stage the deb from that committed path, never from a laptop path"
      (is (= 2 (count (re-seq (re-pattern (str "J=" blob)) jobs))))
      (is (not (str/includes? jobs "<jank.deb>"))))))

(deftest leg-rules-wire-the-right-layers
  (testing "jank: declared proof, never the Go tagger"
    (is (not (str/includes? jank-defs "tags_action")))
    (is (str/includes? jank-defs "proof_action(ctx, label_text, \"jank\", module, declared, \"declared\", proof)"))
    (is (str/includes? jank-defs "inferred = None")))
  (testing "go: the tagger and the inferred proof"
    (is (str/includes? go-defs "tags_action(ctx, label_text"))
    (is (str/includes? go-defs "proof_action(ctx, label_text, \"glojure\", module, inferred, \"inferred\", proof)"))))

;; ── jank SOURCE → wasm (W4-C, John t206u): jank_library's srcs route and its cached runtimes by digest.
(def jank-wasm-pin "0a48220297ae93bf4ed6de91ae0b52f1bc32ec14c0221099d26ba02aba7da725")

(deftest jank-source-route-wiring
  (testing "the source route: jank → C++, entry template, clang++ against the wasm runtime, binaryen post-link"
    (is (str/includes? jank-defs "mnemonic = \"JankCpp\""))
    (is (str/includes? jank-defs "\"jank_wasm_main.cpp.in\""))
    (is (str/includes? jank-defs "lib/libjank-wasm-runtime.a"))
    (is (str/includes? jank-defs "mnemonic = \"JankWasmOpt\""))
    (is (str/includes? jank-defs "\"--spill-pointers\""))
    (is (str/includes? jank-defs "\"--translate-to-exnref\"")))
  (testing "every runtime of the route is a sister_runtime fetched by digest, never built per target"
    (is (str/includes? jank-defs "Label(\"@sister_jank//:runtime\")"))
    (is (str/includes? jank-defs "Label(\"@sister_jank_wasm//:runtime\")"))
    (is (str/includes? jank-defs "Label(\"@sister_binaryen//:runtime\")"))
    (is (str/includes? module (str "sha256 = \"" jank-wasm-pin "\"")))
    (is (str/includes? module "use_repo(sister, \"sister_binaryen\", \"sister_glojure\", \"sister_jank\", \"sister_jank_wasm\", \"sister_wasi_sdk\")")))
  (testing "the source route still proves against the declared set only"
    (is (str/includes? jank-defs "proof_action(ctx, label_text, \"jank\", module, declared, \"declared\", proof)")))
  (testing "the gate workspace has the jank-source pair; the negative one is manual"
    (is (str/includes? build "name = \"jank_src_hello\""))
    (is (str/includes? build "ns = \"w4c.over-import\""))
    (is (str/includes? build "srcs = [\"fx/jank/src/w4c/over_import.jank\"],\n    caps = {\"jank\": _JANK_SRC_DECLARED},\n    ns = \"w4c.over-import\",\n    tags = [\"manual\"],"))))

(deftest jank-wasm-runtime-recipe-is-not-a-script
  (testing "the recipe is CMake + patches + docs; no .sh / .py in bazel/rules_vs/jank/wasm"
    (doseq [f ["CMakeLists.txt" "wasi-sdk-24-p1-eh.cmake" "unwind/CMakeLists.txt" "README.md"
               "entry/jank_wasm_main.cpp.in" "patches/jank-f3d82d65-wasm32-wasip1.patch"
               "patches/folly-e54ca53-wasi.patch" "patches/llvm-18.1.2-wasm-eh-init-primary-exception.patch"]]
      (is (string? (slurp (str R "jank/wasm/" f))) f)))
  (testing "the measured archive digest (evidence SHA256SUMS, sha256sum of the committed blob) is the MODULE.bazel pin"
    (is (str/includes? (slurp (str R "docs/evidence/venue-w4c/jank-src/SHA256SUMS"))
                       (str jank-wasm-pin "  jank-wasm-runtime-0.1-f3d82d65-wasm32-wasip1.tar.gz")))))

(deftest cc-route-fetches-only-llvm
  ;; W4C-E venue receipt (J 6:26 PM ET): jank_declared_ok, a cc_srcs target, failed at the sister_jank fetch because the
  ;; source route's runtimes were attr defaults, so analysis of every jank_library fetched all of them.
  (testing "no source-route runtime is an attr default of the rule"
    (doseq [r ["@sister_jank//:runtime" "@sister_jank_wasm//:runtime" "@sister_binaryen//:runtime"]]
      (is (not (str/includes? jank-defs (str "default = Label(\"" r "\")"))) r)
      (is (str/includes? jank-defs (str "Label(\"" r "\"),")) r)))
  (testing "the jank_library macro sets them only when srcs are given; llvm stays the only cc-route default"
    (is (str/includes? jank-defs "def jank_library(name, srcs = [], cc_srcs = [], **kwargs):"))
    (is (str/includes? jank-defs "    if srcs:\n        for attr_name, default in _SOURCE_ROUTE_RUNTIMES.items():"))
    (is (str/includes? jank-defs "_jank_library = rule("))
    (is (= 1 (count (re-seq #"default = Label\(" jank-defs))))
    (is (str/includes? jank-defs "\"llvm\": attr.label(default = Label(\"@sister_wasi_sdk//:runtime\")")))
  (testing "the source route refuses a missing runtime by name"
    (is (str/includes? jank-defs "for attr_name in [\"jank_runtime\", \"wasm_runtime\", \"wasm_opt\"]:"))))

(def sister-ext (slurp (str R "sister/extensions.bzl")))

(deftest venue-receipts-d-e-e2
  ;; W4C-D/E/E2 venue re-run receipts (J 9:27/9:29/9:34 PM ET, at 21476d9450): each fails on the code before the fix.
  (testing "W4C-D: the filed cquery is ONE expression (two positionals → 'unexpected token'), its stderr is logged"
    (is (not (str/includes? jobs "--output=files //:minihttp //:miniprobe")))
    (is (not (str/includes? jobs "--output=files //:miniprobe //:minihttp")))
    (is (str/includes? jobs "--output=files '//:minihttp + //:miniprobe' 2>$E/cquery-a.log"))
    (is (str/includes? jobs "--output=files '//:miniprobe + //:minihttp' 2>$E/cquery-b.log"))
    (is (not (re-find #"cquery[^\n]*2>/dev/null" jobs)))
    (is (= 2 (count (re-seq #"test -n \"\$L\" && cp -L \$L \$E/[ab]/" jobs)))))
  (testing "W4C-E: _cc_module puts the wasm32-wasip1 libc++ dir on -isystem (the sandbox drops the empty include/c++/v1
            clang 18 detects the libc++ version from) and refuses an llvm tree without it"
    (is (str/includes? jank-defs "endswith(\"/share/wasi-sysroot/include/wasm32-wasip1/c++/v1/cstdio\")"))
    (is (str/includes? jank-defs "args.add_all([\"-isystem\", libcxx[0].dirname])"))
    (is (str/includes? jank-defs "ships no wasm32-wasip1 libc++ headers")))
  (testing "W4C-E2: a deb fetch extracts data.tar.* after the ar layer, strip_prefix applied to it, members removed"
    (is (str/includes? sister-ext "DEB_DATA_MEMBERS = [\"data.tar.zst\", \"data.tar.xz\", \"data.tar.gz\", \"data.tar.bz2\", \"data.tar\"]"))
    (is (str/includes? sister-ext "        if deb:\n            _extract_deb_data(rctx)"))
    (is (str/includes? sister-ext "strip_prefix = \"\" if deb else rctx.attr.strip_prefix,"))
    (is (str/includes? sister-ext "rctx.extract(archive = data[0], strip_prefix = rctx.attr.strip_prefix)"))
    (is (str/includes? sister-ext "rctx.delete(m)"))
    (is (str/includes? sister-ext "has no data.tar.* member"))
    (is (str/includes? sister-ext "is not in the fetched tree of")))
  (testing "the jank deb's data.tar carries the sister_jank entry (manifest names usr/local/bin/jank)"
    (is (str/includes? module "entry = \"usr/local/bin/jank\""))))

(deftest venue-receipts-rerun2
  ;; W4C-D/E2 venue receipts (J 10:52 PM ET, at be29d7985c): each assertion fails on the code before its fix.
  (testing "W4C-E2 (6671020442): JankCpp runs with its own writable HOME (jank builds its PCH under $HOME/.cache/jank)"
    (is (str/includes? jank-defs "home = ctx.actions.declare_directory(\"%s.jank_home\" % name)"))
    (is (str/includes? jank-defs "        outputs = [outdir, home],\n        env = {\"HOME\": home.path},\n        mnemonic = \"JankCpp\","))
    (testing "the PCH home is not an input of the wasm compile (only outdir's C++ is)"
      (is (str/includes? jank-defs "inputs = depset([entry, outdir], transitive = [llvm.files, wrt.files]),"))
      (is (not (re-find #"inputs = depset\(\[[^\]]*home" jank-defs)))))
  (testing "W4C-D (533d4d7c97): check-build-twice gets tree-relative paths (the vs-run guest mounts the tree root)"
    (is (str/includes? jobs "echo $ER/a/$f $ER/b/$f"))
    (is (not (str/includes? jobs "echo $E/a/$f $E/b/$f")))))
