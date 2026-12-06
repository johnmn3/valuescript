;; caps.vs — the sister's compile-time capability step (src/engine/sister-c): the JDK surface a TeaVM C image reaches
;; (sister.Build's <out>.reachable.txt, one class#method a line) -> its inferred capabilities, canonical EDN, through the
;; same Java Layer-1 table the wasm-gc leg reads (src/vs/toolchain/build_tags_java.edn via vs.toolchain.build-tags-java).
;; A reachable API the table names (exactly, or by its class) crosses and carries its caps; one the table's :findings
;; names (process spawn) is a finding and fails the step. Every other reachable method is computation inside the image.
;; usage: vs run src/engine/sister-c/caps.vs <reachable.txt> <label> <build_tags_java.edn> <out.caps.edn>
(ns sister.caps
  (:require [clojure.string :as str]
            [vs.toolchain.build-tags-java :as tags]))

(let [[reach-p label table-p out] (vec *command-line-args*)
      table (tags/read-table (slurp table-p))
      apis (vec (sort (distinct (remove str/blank? (str/split-lines (slurp reach-p))))))
      named? (fn [api] (not= [:gap] (tags/api-caps table api)))
      res (for [api apis :when (named? api)] [api (tags/api-caps table api)])
      by-api (into (sorted-map) (for [[api [k v]] res :when (= k :caps)] [api v]))
      findings (vec (for [[api [k v]] res :when (= k :finding)] {:finding :no-capability :api api :reason v}))
      caps (into (sorted-set) (mapcat val by-api))]
  (spit out (tags/render {:label label :leg :teavm-c :caps {:teavm caps} :by-api by-api :findings findings}))
  (println (str "sister-caps: " label " reachable-jdk " (count apis) " crossing " (count by-api)
                " caps " (count caps) " findings " (count findings)))
  (when (seq findings) (System/exit 1)))
