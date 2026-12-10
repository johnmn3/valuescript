(ns vs.toolchain.build-starlark-legs
  "vs.toolchain.build-starlark-legs — rendering of the Wave 4 sister-leg targets (glojure_library, glojure_program,
   jank_library; rules_vs //go and //jank, lane W4-C) from their bazel.vs.edn §3.1 target-override form into
   Starlark calls, in buildifier's own layout (name, srcs, deps first, then the other attributes alphabetically;
   lists of one short item inline, longer lists one item per line). The override's :caps is validated by
   build-model against the frozen registry before anything is rendered, and a jank target with no :jank
   declaration is refused (:build-starlark-legs/jank-undeclared) — jank has no tagger to fall back on.
   Pure data → text; W3-B's build-starlark keeps the VS leg (vs_library)."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.toolchain.build-model :as bm]))

(def leg-rules #{:glojure_library :glojure_program :jank_library})

(defn- q [s] (str "\"" s "\""))

(defn- render-value [indent v]
  (cond
    (string? v) (q v)
    (true? v) "True"
    (false? v) "False"
    (map? v) (str "{" (str/join ", " (map (fn [[k x]] (str (q (name k)) ": " (render-value indent x)))
                                          (sort-by (fn [[k _]] (name k)) v))) "}")
    (set? v) (render-value indent (vec (sort v)))
    (sequential? v)
    (let [items (map (fn [x] (render-value (str indent "    ") x)) v)
          one (str "[" (str/join ", " items) "]")]
      (if (and (<= (count v) 1) (< (.-length one) 60))
        one
        (str "[\n" (str/join "" (map (fn [i] (str indent "    " i ",\n")) items)) indent "]")))
    :else (pr-str v)))

(defn- attr-order [k]
  (case k :name "0" :srcs "1" :deps "2" (str "3" (name k))))

(defn render-target
  "{:rule <leg rule> :name … :srcs […] … :caps {:jank #{…}}} -> the Starlark call text (no trailing newline)."
  [t]
  (let [rule (:rule t)]
    (when-not (contains? leg-rules rule)
      (throw (ex-info (str "build-starlark-legs: not a sister-leg rule: " (pr-str rule))
                      {:type :build-starlark-legs/bad-rule :rule rule})))
    (when (contains? t :caps)
      (bm/validate {:bazel/version 1 :module {:name "legs" :version "0"}
                    :targets [{:label (str "//:" (:name t)) :caps (:caps t)}]}))
    (when (and (= rule :jank_library) (not (contains? (or (:caps t) {}) :jank)))
      (throw (ex-info (str "build-starlark-legs: jank target " (:name t) " declares no :caps {:jank #{…}}")
                      {:type :build-starlark-legs/jank-undeclared :name (:name t)})))
    (let [attrs (sort-by (fn [[k _]] (attr-order k)) (dissoc t :rule))]
      (str (name rule) "(\n"
           (str/join "" (map (fn [[k v]] (str "    " (name k) " = " (render-value "    " v) ",\n")) attrs))
           ")"))))
