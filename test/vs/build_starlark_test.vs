(ns build-starlark-test
  "W3-B PREP suite for vs.toolchain.build-starlark (IMPL-PLAN §3.5, §3.1, §4.3): Starlark literals,
   generated labels under bazel/gen/, the canonical BUILD file (golden), the resolver bridges'
   MODULE.bazel inputs, the §3.5 digest header, byte-stable generation (two runs), and hand-edits
   to the fixture EDN changing exactly the expected bodies. The fixture mirrors
   test-fixtures/build/starlark-mini/ (in-test file data, as W1-C's suite does)."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.toolchain.build-cas :as cas]
            [vs.toolchain.build-keys :as bk]
            [vs.toolchain.build-model :as model]
            [vs.toolchain.build-starlark :as sl]
            [vs.toolchain.sha256 :as sha]))

(def edn-text
  (str "{:bazel/version 1\n"
       " :module {:name \"mini\" :version \"0.0.1\"}\n"
       " :deps {:maven [\"org.example:mini-time:0.0.1\"]\n"
       "        :pip [\"mini-path==0.0.1\"]\n"
       "        :go [\"example.org/mini/net v0.0.1\"]}\n"
       " :sisters {:vs {:runtime :wasmtime :version \"45.0.1\"}\n"
       "           :clj {:runtime :teavm :version \"fixture\"}\n"
       "           :lpy {:runtime :wasm-cpython :version \"fixture\"}}\n"
       " :targets [{:label \"//src/mini:mini.vs-only\" :sisters [:vs] :caps {:vs #{\"wasi:cli/stdout\"}}}]\n"
       " :cache {:instance \"team/local\"}}\n"))

(def files
  [{:path "src/app/main.vs" :text "(ns app.main\n  (:require [mini.core :as core]))\n"}
   {:path "src/mini/core.cljc"
    :text "(ns mini.core\n  \"the miniature's one .cljc library\"\n  (:require clojure.string\n            #?(:vs [mini.vs-only :as v] :default [])))\n"}
   {:path "src/mini/vs_only.vs" :text "(ns mini.vs-only {:vs/lang true})\n\n(defn hello [] (println \"hello\"))\n"}])

(defn tree-of [text] (sl/generate-tree (sl/model-from-config text files)))

(defn edit [from to] (str/replace edn-text from to))

(def tree (tree-of edn-text))
(def tm (into {} tree))
(def head (str "# generated from bazel.vs.edn " (sha/hex edn-text) " — do not edit\n"))

(deftest starlark-literals
  (is (= "\"a\\\\b\\\"c\\nd\"" (sl/starlark-str "a\\b\"c\nd")))
  (is (= "[]" (sl/starlark-list [] "")))
  (is (= "[\"x\"]" (sl/starlark-list ["x"] "")))
  (is (= "[\n    \"x\",\n    \"y\",\n]" (sl/starlark-list ["x" "y"] "")))
  (is (= "{\n    \"vs\": [\"wasi:cli/stdout\"],\n}" (sl/starlark-caps {:vs #{"wasi:cli/stdout"}} ""))))

(deftest generated-labels
  (is (= ["src/mini" "mini.core"] (sl/split-label "//src/mini:mini.core")))
  (is (= "bazel/gen/src/mini" (sl/gen-package "src/mini")))
  (is (= "bazel/gen" (sl/gen-package "")))
  (is (= ":mini.core" (sl/gen-label "//src/mini:mini.core" "bazel/gen/src/mini")))
  (is (= "//bazel/gen/src/mini:mini.core" (sl/gen-label "//src/mini:mini.core" "bazel/gen/src/app")))
  (is (= "//:src/mini/core.cljc" (sl/src-label "src/mini/core.cljc"))))

(deftest tree-shape
  (testing "one BUILD.bazel per package under bazel/gen/, the MODULE fragment, the key table, the manifest"
    (is (= ["bazel/gen/deps.MODULE.bazel" "bazel/gen/gen.manifest" "bazel/gen/keys.edn"
            "bazel/gen/src/app/BUILD.bazel" "bazel/gen/src/mini/BUILD.bazel"]
           (vec (map first tree)))))
  (testing "sisters are dialect legs; TeaVM is the :clj sister's provider, not a sister (operator rulings 2026-11-29 06:12/06:13 ET)"
    (let [ss (:sisters (model/read-config edn-text))]
      (is (= [:clj :lpy :vs] (vec (sort (keys ss)))))
      (is (= :teavm (:runtime (get ss :clj))))
      (is (not (contains? ss :teavm)))
      (is (not (contains? ss :teavm-sister)))))
  (testing "every file starts with the §3.5 digest header (the EDN key table's in ;; comment form)"
    (is (every? (fn [[p text]] (str/starts-with? text (if (= p "bazel/gen/keys.edn") (str ";;" (subs head 1)) head))) tree)))
  (testing "rules_vs is loaded from its home, the main-repo package //bazel/rules_vs (John's ruling 2026-11-29); no file names an @rules_vs repo"
    (is (= "//bazel/rules_vs" sl/rules-vs-package))
    (is (every? (fn [[p text]] (or (not (str/ends-with? p "BUILD.bazel"))
                                   (str/includes? text "\nload(\"//bazel/rules_vs/vs:defs.bzl\", ")))
                tree))
    (is (not-any? (fn [[_ text]] (str/includes? text "@rules_vs")) tree)))
  (testing "the canonical BUILD file (golden)"
    (is (= (str head
                "load(\"//bazel/rules_vs/vs:defs.bzl\", \"vs_library\")\n"
                "\n"
                "vs_library(\n"
                "    name = \"app.main\",\n"
                "    ns = \"app.main\",\n"
                "    srcs = [\"//:src/app/main.vs\"],\n"
                "    deps = [\"//bazel/gen/src/mini:mini.core\"],\n"
                "    sisters = [\n"
                "        \"clj\",\n"
                "        \"lpy\",\n"
                "        \"vs\",\n"
                "    ],\n"
                "    unit = \"ns\",\n"
                ")\n")
           (get tm "bazel/gen/src/app/BUILD.bazel"))))
  (testing "overrides reach the call site: :sisters narrowed, :caps rendered; same-package deps relative"
    (let [mini (get tm "bazel/gen/src/mini/BUILD.bazel")]
      (is (str/includes? mini "    name = \"mini.vs-only\",\n    ns = \"mini.vs-only\",\n    srcs = [\"//:src/mini/vs_only.vs\"],\n    deps = [],\n    sisters = [\"vs\"],\n    unit = \"ns\",\n    caps = {\n        \"vs\": [\"wasi:cli/stdout\"],\n    },\n)\n"))
      (is (str/includes? mini "    deps = [\":mini.vs-only\"],\n"))))
  (testing "the resolver bridges' inputs, reconciled to W3-C rules_vs @ 6968085b: the @deps bridge is deps.bzl's lock tag"
    (let [m (get tm "bazel/gen/deps.MODULE.bazel")]
      (is (= (str (sl/header (sha/hex edn-text))
                  "\n# :maven requests (pinned at lock time by rules_vs tools/deps_render.vs):\n"
                  "#   \"org.example:mini-time:0.0.1\"\n"
                  "deps = use_extension(\"//bazel/rules_vs/vs:deps.bzl\", \"deps\")\n"
                  "deps.lock(\n"
                  "    json = \"//build/deps:deps_lock.json\",\n"
                  "    build = \"//build/deps:deps.BUILD.bazel\",\n"
                  ")\n"
                  "use_repo(deps, \"deps\")\n"
                  "\n# no rules_vs bridge yet for :pip (IMPL-PLAN §3.5 names @pip); requests:\n"
                  "#   \"mini-path==0.0.1\"\n"
                  "\n# no rules_vs bridge yet for :go (IMPL-PLAN §3.5 names @go); requests:\n"
                  "#   \"example.org/mini/net v0.0.1\"\n")
             m))
      (testing "no call against an extension rules_vs does not define"
        (is (not (str/includes? m "extensions.bzl")))
        (is (not (str/includes? m "use_repo(pip")))
        (is (not (str/includes? m "use_repo(go"))))))
  (testing "no :deps → the fragment is the header alone (nothing to include but a valid empty fragment)"
    (is (= (sl/header "d") (sl/render-module {} "d"))))
  (testing "an ecosystem with no §3.5 bridge is named, never dropped"
    (is (str/includes? (get (into {} (tree-of (edit ":go [" ":npm [\"left-pad@1.3.0\"] :go ["))) "bazel/gen/deps.MODULE.bazel")
                       "# no resolver bridge in IMPL-PLAN §3.5 for: npm\n")))
  (testing "the manifest: header + one sha256 line per other file"
    (let [m (get tm "bazel/gen/gen.manifest")]
      (is (str/includes? m (str (sha/hex (get tm "bazel/gen/src/app/BUILD.bazel")) " bazel/gen/src/app/BUILD.bazel\n"))))))

(deftest byte-stable
  (let [a (tree-of edn-text) b (tree-of edn-text)]
    (is (= a b))
    (is (= [] (sl/changed-paths a b)))))

(deftest hand-edit-changes-exactly-expected
  (testing "an override on one target: its package's body changes, nothing else's; every header moves"
    (let [e (tree-of (edit ":targets [" ":targets [{:label \"//src/app:app.main\" :unit :lib} "))]
      (is (= ["bazel/gen/src/app/BUILD.bazel"] (sl/body-changed-paths tree e)))
      (is (= (vec (map first tree)) (sl/changed-paths tree e)))
      (is (str/includes? (get (into {} e) "bazel/gen/src/app/BUILD.bazel") "    unit = \"lib\",\n"))))
  (testing "a new :pip request changes only the MODULE fragment's body"
    (is (= ["bazel/gen/deps.MODULE.bazel"]
           (sl/body-changed-paths tree (tree-of (edit ":pip [\"mini-path==0.0.1\"]" ":pip [\"mini-path==0.0.1\" \"mini-time==0.0.2\"]"))))))
  (testing "an override naming an unseen target is an error (W1-C's rule, carried through)"
    (is (some? (try (tree-of (edit ":targets [" ":targets [{:label \"//src/mini:ghost\" :unit :lib} "))
                    nil
                    (catch Exception e e))))))

(defn err-type [thunk] (try (thunk) nil (catch Exception e (:type (ex-data e)))))

(deftest read-through-build-model
  (testing "the fixture EDN validates under W1-A's §3.1 validator"
    (is (map? (model/read-config edn-text))))
  (testing "drift measured: the pre-W1-A fixture's :cache {:remote nil} is a schema violation"
    (is (= :build-model/bad-cache
           (err-type #(tree-of (edit ":cache {:instance" ":cache {:remote nil :instance"))))))
  (testing "validation errors surface through the generator, by class"
    (is (= :build-model/unknown-key (err-type #(tree-of (edit ":module" ":bogus 1 :module")))))
    (is (= :build-model/unknown-capability
           (err-type #(tree-of (edit "wasi:cli/stdout" "wasi:not/a-cap")))))
    (is (= :build-model/unresolved-dep
           (err-type #(tree-of (edit ":targets [" ":targets [{:label \"//src/app:app.main\" :deps [\"//src/mini:nope\"]} ")))))))

;; ── tree stamp (D3) and the key table (§3.3, engine B's action shape) ─────────────────────

(def mdl (sl/model-from-config edn-text files))
(defn sd [p] (get (:src-digests mdl) p))
(def table (sl/key-table (:targets mdl) sd))

(deftest tree-stamp
  (is (= (sha/hex (get tm "bazel/gen/gen.manifest")) (sl/tree-stamp tree)))
  (is (nil? (sl/tree-stamp [])))
  (testing "an override moves the stamp"
    (is (not= (sl/tree-stamp tree) (sl/tree-stamp (tree-of (edit ":sisters [:vs]" ":sisters [:vs] :unit :lib")))))))

(deftest key-table
  (testing "source digests are build-cas/digest of each source's text (engine B's)"
    (is (= (cas/digest (:text (first files))) (sd "src/app/main.vs")))
    (is (= 64 (count (sd "src/mini/core.cljc")))))
  (testing "one key per VS-leg target, keyed by the build-gen label"
    (is (= ["//src/app:app.main" "//src/mini:mini.core" "//src/mini:mini.vs-only"] (vec (sort (keys table))))))
  (testing "a unit digest is W1-B's unit-digest over the source's digest, no records (W0-B)"
    (is (= (bk/unit-digest {:unit :ns :sister :vs :records [] :srcs [(sd "src/mini/vs_only.vs")]})
           (get (sl/unit-digests (:targets mdl) sd) "//src/mini:mini.vs-only"))))
  (testing "the key is W1-B's action-key over engine B's action fields (repl-build), pinned field by field"
    (let [u (sl/unit-digests (:targets mdl) sd)]
      (is (= (bk/action-key {:rule :vs.build/vs-leg-1
                             :tool {:id "vs.toolchain.repl-build" :digest "vs-leg-1"}
                             :cmd ["vs-leg" "src/app/main.vs"]
                             :env {}
                             :inputs [(get u "//src/mini:mini.core") (get u "//src/app:app.main")]
                             :sister :vs
                             :unit :ns
                             :grant nil})
             (get table "//src/app:app.main")))))
  (testing "deterministic: targets in another order, same table"
    (is (= table (sl/key-table (vec (reverse (:targets mdl))) sd))))
  (testing "a leaf's source edit re-keys the leaf and its direct dependent only"
    (let [sd2 (fn [p] (if (= p "src/mini/vs_only.vs") (cas/digest "(ns mini.vs-only)") (sd p)))
          t2 (sl/key-table (:targets mdl) sd2)]
      (is (not= (get table "//src/mini:mini.vs-only") (get t2 "//src/mini:mini.vs-only")))
      (is (not= (get table "//src/mini:mini.core") (get t2 "//src/mini:mini.core")))
      (is (= (get table "//src/app:app.main") (get t2 "//src/app:app.main")))))
  (testing "a target with no :vs sister has no VS leg: no key, and it is no dependent's input"
    (let [m2 (sl/model-from-config (edit ":sisters [:vs]" ":sisters [:lpy]") files)
          t3 (sl/key-table (:targets m2) sd)]
      (is (= ["//src/app:app.main" "//src/mini:mini.core"] (vec (sort (keys t3)))))
      (is (not= (get table "//src/mini:mini.core") (get t3 "//src/mini:mini.core"))))))

(deftest key-table-in-the-tree
  (let [txt (get tm "bazel/gen/keys.edn")]
    (testing "the harness format: {:source :generator :keys {label key}} after ;; header lines"
      (is (= {:source :generator :keys table} (read-string txt)))
      (is (str/starts-with? txt (str ";; generated from bazel.vs.edn " (sha/hex edn-text) " — do not edit\n"))))
    (testing "listed in the manifest, so check-build-gen-fresh covers it"
      (is (str/includes? (get tm "bazel/gen/gen.manifest") (str (sha/hex txt) " bazel/gen/keys.edn\n"))))
    (testing "a source edit changes exactly the key table's body (and the manifest's)"
      (let [files2 (mapv (fn [f] (if (= (:path f) "src/mini/vs_only.vs") (assoc f :text (str (:text f) "\n(defn bye [] 1)\n")) f)) files)
            tree2 (sl/generate-tree (sl/model-from-config edn-text files2))]
        (is (= ["bazel/gen/keys.edn"] (sl/body-changed-paths tree tree2)))))
    (testing "empty table when no target has a VS leg"
      (is (= {:source :generator :keys {}}
             (read-string (sl/render-key-table {} "d")))))))
