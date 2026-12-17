(ns vs.toolchain.bazel-parse-check
  "vs.toolchain.bazel-parse-check — the venue's parse-only check of the generated Starlark tree
   (Bazel build-out W3-B; IMPL-PLAN §3.5, §5 Wave 3 prep). W3-A's workspace skeleton does not exist
   yet, so this namespace lays out a THROWAWAY workspace per include() case:

     <out>/<case>/ws/MODULE.bazel        module + include(<case label>) of deps.MODULE.bazel
     <out>/<case>/ws/BUILD.bazel         the root package: exports_files(glob([\"src/**\"]) + lock)
     <out>/<case>/ws/bazel/gen/**        the checked-in generated tree, copied as is
     <out>/<case>/ws/src/…               exactly the sources the tree names as //:src/… labels
     <out>/<case>/ws/bazel.lock.edn      the lock the MODULE fragment's tags name
     <out>/<case>/ws/bazel/rules_vs/…    a STAND-IN rules_vs at its home (John's ruling 2026-11-29:
                                         the main-repo package //bazel/rules_vs): vs_library and the
                                         deps extension's lock tag as attribute/tag schemas only — no
                                         actions, no implementation logic. It is a parse harness, not
                                         rules_vs, and invents nothing of W3-C's action shape.

   and names the exact bazel query commands the venue runs (parse every BUILD file; resolve every
   deps/srcs label). Two include() label forms are tried because Bazel's docs don't settle whether
   the label must name an existing package (P2). No records for this namespace (W0-B ruling)."
  (:require [clojure.string :as str]))

(def include-cases
  "case name -> the include() label of bazel/gen/deps.MODULE.bazel tried in that case (P2)."
  [["A" "//bazel/gen:deps.MODULE.bazel"]
   ["B" "//:bazel/gen/deps.MODULE.bazel"]])

(def stub-files
  "The stand-in rules_vs, as [path text] under its home bazel/rules_vs/: attribute and tag schemas
   only, no actions."
  [["vs/BUILD.bazel" ""]
   ["vs/defs.bzl"
    (str "# PARSE STAND-IN (W3-B parse check): attribute schema only, no actions. Not rules_vs.\n"
         "def _noop(ctx):\n"
         "    return []\n"
         "\n"
         "vs_library = rule(\n"
         "    implementation = _noop,\n"
         "    attrs = {\n"
         "        \"ns\": attr.string(),\n"
         "        \"srcs\": attr.label_list(allow_files = True),\n"
         "        \"deps\": attr.label_list(),\n"
         "        \"sisters\": attr.string_list(),\n"
         "        \"unit\": attr.string(),\n"
         "        \"caps\": attr.string_list_dict(),\n"
         "    },\n"
         ")\n")]
   ["vs/deps.bzl"
    (str "# PARSE STAND-IN (W3-B parse check): the deps extension's lock tag schema; an empty @deps. Not rules_vs.\n"
         "def _empty_repo(rctx):\n"
         "    rctx.file(\"BUILD.bazel\", \"\")\n"
         "\n"
         "_empty = repository_rule(implementation = _empty_repo)\n"
         "\n"
         "def _deps(mctx):\n"
         "    _empty(name = \"deps\")\n"
         "\n"
         "_lock = tag_class(attrs = {\"json\": attr.label(), \"build\": attr.label()})\n"
         "\n"
         "deps = module_extension(implementation = _deps, tag_classes = {\"lock\": _lock})\n")]])

(defn src-paths
  "The root-relative source paths the generated tree names as //:<path> labels (P1), sorted and
   distinct. tree is [[path text] …]."
  [tree]
  (let [marker "\"//:"]
    (vec (sort (distinct
                (mapcat (fn [[_ text]]
                          (loop [from 0 acc []]
                            (let [i (vs.core/byte-index-of text marker from)]
                              (if (nil? i)
                                acc
                                (let [s (+ i (vs.core/byte-count marker))
                                      e (vs.core/byte-index-of text "\"" s)]
                                  (recur (inc e) (conj acc (vs.core/byte-subs text s e))))))))
                        tree))))))

(defn module-text
  "The throwaway root MODULE.bazel for one include() label."
  [include-label]
  (str "# W3-B parse check: throwaway workspace, not W3-A's skeleton.\n"
       "module(name = \"valuescript_parse_check\")\n"
       "\n"
       "include(\"" include-label "\")\n"))

(def root-build-text
  "# W3-B parse check: the root package exports the sources the generated tree labels //:src/….\nexports_files(glob([\"src/**\"]) + [\"bazel.lock.edn\"])\n")

(defn case-files
  "All files of one case as [path text], paths relative to the out dir, sorted. tree is the
   generated tree, srcs {path text} the sources it names, lock the bazel.lock.edn text (or nil)."
  [case-name include-label tree srcs lock]
  (let [ws (str case-name "/ws/")
        rv (str ws "bazel/rules_vs/")]
    (vec (sort-by first
                  (concat [[(str ws "MODULE.bazel") (module-text include-label)]
                           [(str ws "BUILD.bazel") root-build-text]]
                          (when lock [[(str ws "bazel.lock.edn") lock]])
                          (map (fn [[p t]] [(str ws p) t]) tree)
                          (map (fn [[p t]] [(str ws p) t]) (sort-by first srcs))
                          (map (fn [[p t]] [(str rv p) t]) stub-files))))))

(defn commands
  "The exact venue commands for one case under out (run from the checkout root), in order."
  [out case-name]
  (let [cd (str "cd " out "/" case-name "/ws && ")]
    [(str cd "bazel query '//bazel/gen/...' --output=label > ../query.txt; echo \"case " case-name " query rc=$? targets=$(wc -l < ../query.txt)\"")
     (str cd "bazel query 'deps(//bazel/gen/...)' --output=label > ../deps.txt; echo \"case " case-name " deps rc=$? labels=$(wc -l < ../deps.txt)\"")
     (str cd "bazel shutdown")]))

(defn vs-library-count
  "How many vs_library( call sites the tree's BUILD files carry: the expected query target count."
  [tree]
  (reduce + (map (fn [[p text]]
                   (if (str/ends-with? p "BUILD.bazel")
                     (loop [from 0 n 0]
                       (let [i (vs.core/byte-index-of text "\nvs_library(" from)]
                         (if (nil? i) n (recur (inc i) (inc n)))))
                     0))
                 tree)))
