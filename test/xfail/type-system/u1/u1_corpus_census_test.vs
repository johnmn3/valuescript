;; vs-test-timeout: 600
;; gaps: TS-U1.11
(ns u1-corpus-census-test
  "Unit 1 of docs/type-system/PLAN.md (docs/type-system/U1-types-as-facts.md §3 step 8): the done bar's first half. Every
   corpus definition has a type, or Any with a reason. A record whose source is one of the thirteen corpus files
   (docs/build.md:171) carries exactly one `type 1` line. Every line is canonical and closed (no session-internal :Call
   predicate), and every Any reason is from the closed list. All thirteen corpus files are marked (language) namespaces
   today. Their number operations answer under the JavaScript-number model, which the one type model (Clojure's, PLAN §9
   point 8) does not describe, so they read [:any [:lang-model ...]] (spec §2.9). That counts as Any with a reason. Closure records (clo-), rest arms (\\x01va) and kernel-port
   records carry none. MEASURED 2026-12-11: 7,652 corpus definition records in records/.
   Red today: no record has a type line (grep -rl '^type 1 ' records finds none)."
  (:require [clojure.test :refer [deftest is]]
            [clojure.string :as str]
            [vs.analyzer :as an]
            [vs.toolchain.records :as rec]))

(def corpus
  #{"src/vs/reader.vs" "src/vs/ir.vs" "src/vs/analyzer_scope.vs" "src/vs/macros.vs" "src/vs/analyzer.vs"
    "src/vs/core.vs" "src/vs/jit/wasm_numtype.vs" "src/vs/jit/wasm_builder.vs" "src/vs/jit_wasm.vs"
    "src/vs/jit/runtime_abi.vs" "src/vs/compiler_utils.vs" "src/vs/wasm/backend.vs" "src/vs/wasm/encode.vs"})

(def reasons
  #{":eval" ":apply-unknown" ":multimethod" ":macro" ":set!" ":call-any" ":union-width" ":loop-widen"
    ":recursive-type" ":ambiguous" "[:with-redefs" "[:dynamic" "[:no-summary" "[:interop" "[:open-protocol"
    "[:arity" "[:no-instance" "[:refused" "[:lang-model"})

(defn- type-lines [text] (filter #(str/starts-with? % "type ") (str/split-lines text)))

(defn- reason-heads [s]          ;; the head of every Any reason in a type text
  (map second (re-seq #"\[:any (\[:[a-z!-]+|:[a-z!-]+)" s)))

(def rest-arm (str (char 1) "va"))

;; [[relpath dir raw] …]: every definition directory holding a record (records.vs:349 all-defs)
(def recs (delay (mapv (fn [[rel _ raw]] [rel raw]) (rec/all-defs (str (System/getenv "PWD") "/records")))))

(deftest every-corpus-definition-has-one-type-line
  (let [corp (filter (fn [[_ text]] (contains? corpus (:source (rec/read-record text)))) @recs)
        defs (remove (fn [[_ text]] (let [nm (:name (rec/read-record text))]
                                      (or (str/includes? nm "/clo-") (str/includes? nm rest-arm))))
                     corp)]
    (is (>= (count defs) 7000))                           ;; the census found the corpus (7,652 on 2026-12-11)
    (doseq [[path text] defs]
      (is (= 1 (count (type-lines text))) path)
      (is (str/starts-with? (first (type-lines text)) "type 1 ") path))))

(deftest every-type-line-is-canonical-closed-and-reasoned
  (doseq [[path text] @recs
          line (type-lines text)]
    (let [t (subs line 7)]
      (is (= t (an/ty-canon t)) path)
      (is (not (str/includes? t "[:Call ")) path)
      (doseq [h (reason-heads t)] (is (contains? reasons h) (str path " " h))))))

(deftest no-type-line-outside-a-definition
  (doseq [[path text] @recs]
    (let [r (rec/read-record text)
          nm (or (:name r) "")]
      (when (or (str/includes? nm "/clo-") (str/includes? nm rest-arm)
                (str/starts-with? (or (:source r) "") "src/vs/kernel/"))
        (is (empty? (type-lines text)) path)))))
